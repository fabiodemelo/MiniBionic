//! Token counts per reply, read from Bionic's server log
//! (~/.lmstudio/apps/bionic/server-logs/YYYY-MM/YYYY-MM-DD.N.log).
use chrono::{NaiveDate, NaiveDateTime};
use regex::Regex;
use serde::Serialize;
use std::path::{Path, PathBuf};
use std::sync::LazyLock;

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Reply {
    #[serde(skip)]
    pub time: Option<NaiveDateTime>,
    pub completion_tokens: i64,
    pub tokens_per_second: f64,
    pub prompt_tokens: Option<i64>,
}

#[derive(Debug, Clone, PartialEq, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Summary {
    pub replies: usize,
    pub total_completion_tokens: i64,
    pub last: Option<Reply>,
}

impl Summary {
    pub fn new(replies: &[Reply]) -> Self {
        Self {
            replies: replies.len(),
            total_completion_tokens: replies.iter().map(|r| r.completion_tokens).sum(),
            last: replies.last().cloned(),
        }
    }
}

// oMLX: "Chat completion: model=…, 564 tokens in 18.72s (46.4 tok/s), prompt: 41589,"
static OMLX: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"Chat completion: .*?, (\d+) tokens in [\d.]+s \(([\d.]+) tok/s\), prompt: (\d+)")
        .unwrap()
});
// llama.cpp: "| prompt eval time = … / 88852 tokens" then "|   eval time = … / 169 tokens (…, 17.16 tokens per second)"
static LLAMA_PROMPT: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"\| prompt eval time =\s+[\d.]+ ms /\s+(\d+) tokens").unwrap());
static LLAMA_EVAL: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"\|\s+eval time =\s+[\d.]+ ms /\s+(\d+) tokens \(.*?([\d.]+) tokens per second\)")
        .unwrap()
});
static STAMP: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\]").unwrap());

pub fn timestamp(text: &str) -> Option<NaiveDateTime> {
    NaiveDateTime::parse_from_str(text, "%Y-%m-%d %H:%M:%S").ok()
}

pub fn parse(log: &str) -> Vec<Reply> {
    let mut replies = Vec::new();
    let mut last_time = None;
    let mut pending_prompt = None;
    for line in log.lines() {
        if let Some(c) = STAMP.captures(line) {
            last_time = timestamp(&c[1]);
        }
        if let Some(c) = OMLX.captures(line) {
            if let (Ok(tokens), Ok(speed)) = (c[1].parse(), c[2].parse()) {
                replies.push(Reply {
                    time: last_time,
                    completion_tokens: tokens,
                    tokens_per_second: speed,
                    prompt_tokens: c[3].parse().ok(),
                });
                continue;
            }
        }
        if let Some(c) = LLAMA_PROMPT.captures(line) {
            pending_prompt = c[1].parse().ok();
            continue;
        }
        if let Some(c) = LLAMA_EVAL.captures(line) {
            if let (Ok(tokens), Ok(speed)) = (c[1].parse(), c[2].parse()) {
                replies.push(Reply {
                    time: last_time,
                    completion_tokens: tokens,
                    tokens_per_second: speed,
                    prompt_tokens: pending_prompt.take(),
                });
            }
        }
    }
    replies
}

/// Today's log files, oldest first (Bionic starts a new ".N" file on each launch).
pub fn todays_log_files(root: &Path, today: NaiveDate) -> Vec<PathBuf> {
    let day = today.format("%Y-%m-%d").to_string();
    let folder = root.join(&day[..7]);
    let Ok(entries) = std::fs::read_dir(&folder) else {
        return Vec::new();
    };
    let mut names: Vec<String> = entries
        .filter_map(|e| e.ok()?.file_name().into_string().ok())
        .filter(|name| name.starts_with(&day) && name.ends_with(".log"))
        .collect();
    names.sort_by_key(|name| launch_number(name));
    names.into_iter().map(|name| folder.join(name)).collect()
}

/// "2026-12-13.10.log" -> 10, so ".10" sorts after ".9".
fn launch_number(name: &str) -> (u64, String) {
    let middle = name
        .trim_end_matches(".log")
        .rsplit('.')
        .next()
        .unwrap_or("");
    (middle.parse().unwrap_or(0), name.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    const OMLX_LOG: &str = "[2026-12-13 08:01:02][DEBUG] INFO:omlx.server:Chat completion: model=lmstudio-05, 27 tokens in 0.86s (51.8 tok/s), prompt: 26400, finish_reason=tool_calls\n[2026-12-13 12:38:17][DEBUG] INFO:omlx.server:Chat completion: model=lmstudio-05, 564 tokens in 18.72s (46.4 tok/s), prompt: 41589, finish_reason=tool_calls\n";

    const LLAMA_LOG: &str = "[2026-11-21 15:48:56][DEBUG] 3.38.058.769 I slot print_timing: id  0 | task 0 | prompt eval time =  192954.47 ms / 88852 tokens (    2.17 ms per token,   460.48 tokens per second)\r\n3.38.058.772 I slot print_timing: id  0 | task 0 |        eval time =    9791.59 ms /   169 tokens (   58.28 ms per token,    17.16 tokens per second)\r\n";

    #[test]
    fn reads_omlx_completion_lines() {
        let stats = parse(OMLX_LOG);
        assert_eq!(stats.len(), 2);
        assert_eq!(stats[1].completion_tokens, 564);
        assert_eq!(stats[1].tokens_per_second, 46.4);
        assert_eq!(stats[1].prompt_tokens, Some(41589));
        assert_eq!(stats[1].time, timestamp("2026-12-13 12:38:17"));
    }

    #[test]
    fn reads_llama_cpp_timings_and_pairs_the_prompt_size_with_windows_line_endings() {
        let stats = parse(LLAMA_LOG);
        assert_eq!(stats.len(), 1);
        assert_eq!(stats[0].completion_tokens, 169);
        assert_eq!(stats[0].tokens_per_second, 17.16);
        assert_eq!(stats[0].prompt_tokens, Some(88852));
    }

    #[test]
    fn summary_totals_output_tokens_and_keeps_the_last_reply() {
        let summary = Summary::new(&parse(OMLX_LOG));
        assert_eq!(summary.replies, 2);
        assert_eq!(summary.total_completion_tokens, 591);
        assert_eq!(summary.last.unwrap().completion_tokens, 564);
    }

    #[test]
    fn an_empty_log_gives_an_empty_summary() {
        let summary = Summary::new(&parse(""));
        assert_eq!(summary.replies, 0);
        assert!(summary.last.is_none());
    }

    #[test]
    fn finds_todays_files_in_launch_order() {
        let root = tempfile::tempdir().unwrap();
        let folder = root.path().join("2026-12");
        std::fs::create_dir_all(&folder).unwrap();
        for name in [
            "2026-12-13.10.log",
            "2026-12-13.2.log",
            "2026-12-12.1.log",
            "2026-12-13.1.txt",
        ] {
            std::fs::write(folder.join(name), "").unwrap();
        }
        let today = NaiveDate::from_ymd_opt(2026, 12, 13).unwrap();
        let names: Vec<_> = todays_log_files(root.path(), today)
            .iter()
            .map(|p| p.file_name().unwrap().to_string_lossy().into_owned())
            .collect();
        assert_eq!(names, ["2026-12-13.2.log", "2026-12-13.10.log"]);
    }

    #[test]
    fn missing_log_folder_gives_no_files() {
        let today = NaiveDate::from_ymd_opt(2026, 12, 13).unwrap();
        assert!(todays_log_files(Path::new("/no/such/folder"), today).is_empty());
    }
}
