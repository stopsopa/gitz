/**
 * Small helpers used everywhere: env vars, colors, starting other programs (git, curl, ...).
 *
 * Other programs are always started with their arguments as they are (no shell), and an exit
 * code other than 0 is not an error of run(): the caller looks at `code`.
 */
use std::ffi::OsStr;
use std::fs;
use std::io::{IsTerminal, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

fn colors() -> bool {
    std::env::var_os("NO_COLOR").is_none() && std::io::stderr().is_terminal()
}

fn paint(code: &str, text: &str) -> String {
    if colors() {
        format!("\x1b[{code}m{text}\x1b[0m")
    } else {
        text.to_string()
    }
}

// for what goes to stderr (messages of the hooks and of the filter)
pub fn green(text: &str) -> String {
    paint("32", text)
}

pub fn red(text: &str) -> String {
    paint("31", text)
}

pub fn yellow(text: &str) -> String {
    paint("33", text)
}

fn paint_out(code: &str, text: &str) -> String {
    if std::env::var_os("NO_COLOR").is_none() && std::io::stdout().is_terminal() {
        format!("\x1b[{code}m{text}\x1b[0m")
    } else {
        text.to_string()
    }
}

// for what goes to stdout (what the commands print)
pub fn green_out(text: &str) -> String {
    paint_out("32", text)
}

pub fn red_out(text: &str) -> String {
    paint_out("31", text)
}

pub fn yellow_out(text: &str) -> String {
    paint_out("33", text)
}

pub fn home() -> Option<PathBuf> {
    match std::env::var_os("HOME") {
        Some(h) if !h.is_empty() => Some(PathBuf::from(h)),
        _ => None,
    }
}

// "~/x" -> "<home>/x", everything else untouched
pub fn expand_tilde(path: &str) -> PathBuf {
    if path == "~" {
        if let Some(h) = home() {
            return h;
        }
    }
    if let Some(rest) = path.strip_prefix("~/") {
        if let Some(h) = home() {
            return h.join(rest);
        }
    }
    PathBuf::from(path)
}

// env var, where empty means not defined
pub fn env(name: &str) -> Option<String> {
    match std::env::var(name) {
        Ok(v) if !v.trim().is_empty() => Some(v.trim().to_string()),
        _ => None,
    }
}

pub struct Out {
    pub code: Option<i32>,
    pub stdout: Vec<u8>,
    pub stderr: Vec<u8>,
}

impl Out {
    pub fn success(&self) -> bool {
        self.code == Some(0)
    }
    pub fn stdout_text(&self) -> String {
        String::from_utf8_lossy(&self.stdout).to_string()
    }
    pub fn stderr_text(&self) -> String {
        String::from_utf8_lossy(&self.stderr).to_string()
    }
}

/**
 * Starts a program, gives it `stdin` (nothing: /dev/null), waits and returns everything it
 * printed. Err only when the program could not be started.
 */
pub fn run<S: AsRef<OsStr>>(
    program: &str,
    args: &[S],
    cwd: Option<&Path>,
    stdin: Option<&[u8]>,
) -> std::io::Result<Out> {
    let mut command = Command::new(program);
    command.args(args).stdout(Stdio::piped()).stderr(Stdio::piped());
    command.stdin(if stdin.is_some() { Stdio::piped() } else { Stdio::null() });
    if let Some(cwd) = cwd {
        command.current_dir(cwd);
    }
    let mut child = command.spawn()?;

    // written from another thread: a program which prints a lot before it reads would block
    let writer = match (child.stdin.take(), stdin) {
        (Some(mut pipe), Some(data)) => {
            let data = data.to_vec();
            Some(std::thread::spawn(move || {
                let _ = pipe.write_all(&data);
            }))
        }
        _ => None,
    };
    let out = child.wait_with_output()?;
    if let Some(writer) = writer {
        let _ = writer.join();
    }
    Ok(Out {
        code: out.status.code(),
        stdout: out.stdout,
        stderr: out.stderr,
    })
}

pub fn is_url(source: &str) -> bool {
    source.starts_with("http://") || source.starts_with("https://")
}

// content of an url, through curl (fallback wget): no http / tls crate needed
pub fn download(url: &str) -> Result<Vec<u8>, String> {
    let attempts: [(&str, &[&str]); 2] = [("curl", &["-fsSL"]), ("wget", &["-q", "-O", "-"])];
    let mut last = String::from("neither curl nor wget found");
    for (program, args) in attempts {
        let mut all: Vec<&str> = args.to_vec();
        all.push(url);
        match run(program, &all, None, None) {
            Ok(o) if o.success() && !o.stdout.is_empty() => return Ok(o.stdout),
            Ok(o) => {
                last = format!("{program} failed for >{url}<: {}", o.stderr_text().trim());
                // the program exists and answered, the other one would say the same
                break;
            }
            Err(_) => continue,
        }
    }
    Err(last)
}

// content of an url or of a local file ("~/" expanded)
pub fn fetch(source: &str) -> Result<Vec<u8>, String> {
    if is_url(source) {
        download(source)
    } else {
        let path = expand_tilde(source);
        fs::read(&path).map_err(|e| format!("can't read >{}<: {e}", path.display()))
    }
}

// A new file moved into its place: never a half written file under the final name
pub fn write_atomic(path: &Path, data: &[u8]) -> Result<(), String> {
    let mut name = path.file_name().unwrap_or_default().to_os_string();
    name.push(format!(".gitz-{}.tmp", std::process::id()));
    let tmp = path.with_file_name(name);
    fs::write(&tmp, data)
        .and_then(|_| fs::rename(&tmp, path))
        .map_err(|e| {
            let _ = fs::remove_file(&tmp);
            format!("can't write >{}<: {e}", path.display())
        })
}

// "a, b, c" for messages
pub fn join(items: &[String]) -> String {
    items.join(", ")
}
