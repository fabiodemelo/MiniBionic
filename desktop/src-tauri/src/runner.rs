//! Runs a command, collects stdout and stderr together, and kills it after a timeout.
use std::ffi::OsStr;
use std::path::Path;
use std::process::Stdio;
use std::time::Duration;
use tokio::process::Command;

pub struct CommandResult {
    pub success: bool,
    pub output: String,
}

/// A command with no console window on Windows and plain (uncolored) output.
pub fn command(program: &Path) -> Command {
    let mut cmd = Command::new(program);
    cmd.env("NO_COLOR", "1")
        .stdin(Stdio::null())
        .kill_on_drop(true);
    #[cfg(windows)]
    {
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
    cmd
}

/// `env` is added on top of the app's own environment.
pub async fn run(
    program: &Path,
    args: &[&str],
    env: &[(&str, &OsStr)],
    timeout: Duration,
) -> Result<CommandResult, String> {
    let child = command(program)
        .args(args)
        .envs(env.iter().copied())
        .output();
    match tokio::time::timeout(timeout, child).await {
        Err(_) => Err(format!(
            "{} {} took too long",
            display_name(program),
            args.first().unwrap_or(&"")
        )),
        Ok(Err(error)) => Err(format!("couldn't run {}: {error}", display_name(program))),
        Ok(Ok(out)) => {
            let mut output = String::from_utf8_lossy(&out.stdout).into_owned();
            output.push_str(&String::from_utf8_lossy(&out.stderr));
            Ok(CommandResult {
                success: out.status.success(),
                output,
            })
        }
    }
}

fn display_name(program: &Path) -> String {
    program
        .file_stem()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_default()
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;

    #[tokio::test]
    async fn passes_extra_environment_values_to_the_command() {
        let result = run(
            Path::new("/usr/bin/env"),
            &[],
            &[("MINI_BIONIC_TEST", OsStr::new("yes"))],
            Duration::from_secs(10),
        )
        .await
        .unwrap();
        assert!(result.success);
        assert!(result.output.contains("MINI_BIONIC_TEST=yes"));
    }
}
