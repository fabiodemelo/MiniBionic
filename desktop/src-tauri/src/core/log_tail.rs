//! Keeps today's token stats current by reading only what was added to the log
//! files since the last call, instead of re-parsing megabytes every refresh.
use super::log_stats::{self, Reply, Summary};
use std::collections::HashMap;
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::sync::Mutex;

#[derive(Default)]
pub struct LogTail {
    inner: Mutex<TailState>,
}

#[derive(Default)]
struct TailState {
    offsets: HashMap<PathBuf, u64>,
    replies: Vec<Reply>,
}

impl LogTail {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn update(&self, files: &[PathBuf]) -> Summary {
        let mut state = self
            .inner
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        // A different set of files means a new day: start over.
        let same_files = files.len() == state.offsets.len()
            && files.iter().all(|f| state.offsets.contains_key(f));
        if !same_files {
            state.offsets = files.iter().map(|f| (f.clone(), 0)).collect();
            state.replies.clear();
        }
        for file in files {
            let start = state.offsets.get(file).copied().unwrap_or(0);
            if let Some((read, replies)) = read_new(file, start) {
                state.offsets.insert(file.clone(), start + read);
                state.replies.extend(replies);
            }
        }
        Summary::new(&state.replies)
    }
}

/// Bytes consumed (up to the last complete line) and the replies in them.
fn read_new(file: &Path, start: u64) -> Option<(u64, Vec<Reply>)> {
    let mut handle = std::fs::File::open(file).ok()?;
    handle.seek(SeekFrom::Start(start)).ok()?;
    let mut data = Vec::new();
    handle.read_to_end(&mut data).ok()?;
    // Stop at the last complete line; the rest is read next time.
    let last_newline = data.iter().rposition(|&b| b == b'\n')?;
    let complete = &data[..=last_newline];
    Some((
        complete.len() as u64,
        log_stats::parse(&String::from_utf8_lossy(complete)),
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    const LINE1: &str = "[2026-12-13 08:01:02][DEBUG] INFO:omlx.server:Chat completion: model=m, 27 tokens in 0.86s (51.8 tok/s), prompt: 26400, x\n";
    const LINE2: &str = "[2026-12-13 09:00:00][DEBUG] INFO:omlx.server:Chat completion: model=m, 100 tokens in 2.00s (50.0 tok/s), prompt: 30000, x\n";

    fn temp_file(dir: &tempfile::TempDir, name: &str, text: &str) -> PathBuf {
        let path = dir.path().join(name);
        std::fs::write(&path, text).unwrap();
        path
    }

    #[test]
    fn counts_appended_replies_once() {
        let dir = tempfile::tempdir().unwrap();
        let file = temp_file(&dir, "a.log", LINE1);
        let tail = LogTail::new();
        assert_eq!(tail.update(std::slice::from_ref(&file)).replies, 1);
        std::fs::OpenOptions::new()
            .append(true)
            .open(&file)
            .unwrap()
            .write_all(LINE2.as_bytes())
            .unwrap();
        let summary = tail.update(std::slice::from_ref(&file));
        assert_eq!(summary.replies, 2);
        assert_eq!(summary.total_completion_tokens, 127);
        assert_eq!(tail.update(&[file]).replies, 2);
    }

    #[test]
    fn a_half_written_last_line_waits_for_the_rest() {
        let dir = tempfile::tempdir().unwrap();
        let file = temp_file(&dir, "a.log", &LINE1[..LINE1.len() - 20]);
        let tail = LogTail::new();
        assert_eq!(tail.update(std::slice::from_ref(&file)).replies, 0);
        std::fs::write(&file, format!("{LINE1}{LINE2}")).unwrap();
        assert_eq!(tail.update(&[file]).replies, 2);
    }

    #[test]
    fn a_new_days_files_start_a_fresh_count() {
        let dir = tempfile::tempdir().unwrap();
        let tail = LogTail::new();
        tail.update(&[temp_file(&dir, "a.log", LINE1)]);
        assert_eq!(
            tail.update(&[temp_file(&dir, "b.log", LINE2)])
                .total_completion_tokens,
            100
        );
    }

    #[test]
    fn a_missing_file_counts_nothing() {
        let tail = LogTail::new();
        assert_eq!(tail.update(&[PathBuf::from("/no/such.log")]).replies, 0);
    }
}
