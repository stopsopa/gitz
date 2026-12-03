/**
 * Events: a command of yours which gitz runs when something happened.
 * There is one event:
 *
 *   GITZ_EVENT_ADD      after "gitz add" really changed gitz.sh: new paths were written to
 *                       the list. Never otherwise. (Nothing is staged by gitz add: the
 *                       files are on the list, what git has of them is not changed yet.)
 *
 *     export GITZ_EVENT_ADD="/bin/bash path/to/script.sh"
 *
 * The value is a command line as you would type it (a program and its arguments, quotes
 * work). gitz runs it with /bin/sh and gives it the paths of the files which were ADDED on its
 * STDIN, one path in each line:
 *
 *     printf '.env\nsecrets/token.txt\ndir with space/file.txt\n' | /bin/bash path/to/script.sh
 *
 *   - stdin and not arguments: the arguments of a program have a size limit of the operating
 *     system (about 1 MiB on macOS, with the environment), a list on stdin has none. A path
 *     in the list of gitz never contains a new line, so one line is always exactly one path
 *   - the paths are relative to the root of the repository, exactly as they are written in
 *     gitz.sh. Only the files this call of "gitz add" added: a file which was already on the
 *     list is not among them, and when nothing was added the event is not run at all
 *   - the command is run in the directory "gitz add" was run in, as it is written: a relative
 *     path in the value is relative to that directory
 *   - GITZ_EVENT=ADD and GITZ_ROOT=<root of the repository> are set for it, on top of the
 *     environment gitz was started in (the paths on stdin are relative to GITZ_ROOT)
 *   - not defined: nothing happens, nothing is printed, no process is started
 *   - everything it prints is shown inside a frame, every line marked with the stream it came
 *     from, while the command runs:
 *
 *       ==== GITZ_EVENT_ADD="/bin/bash path/to/script.sh" === start ===
 *       stdout: ...
 *       stderr: ...
 *       ==== GITZ_EVENT_ADD="/bin/bash path/to/script.sh" === end ===
 *
 *     The whole frame goes to the stdout of gitz. Lines of one stream keep their order; which
 *     of two lines printed to different streams comes first can't be guaranteed.
 *   - ITS EXIT CODE IS THE EXIT CODE OF "gitz add". A command which fails makes "gitz add"
 *     fail with the same code, but the event runs AFTER the work: the files are already on the
 *     list, nothing is taken back. (Killed by a signal: 128 + the signal.)
 *   - a command which doesn't read its stdin is fine: the list is just not read
 */
use std::io::{BufRead, BufReader, Read, Write};
use std::os::unix::process::ExitStatusExt;
use std::path::Path;
use std::process::{Command, Stdio};
use std::sync::mpsc;

use crate::util::env;

pub const ENV_ADD: &str = "GITZ_EVENT_ADD";

// every line of one stream of the command, sent to the thread which prints
fn reader(stream: Option<impl Read + Send + 'static>, name: &'static str, lines: mpsc::Sender<(&'static str, String)>) -> Option<std::thread::JoinHandle<()>> {
    let stream = stream?;
    Some(std::thread::spawn(move || {
        let mut input = BufReader::new(stream);
        let mut line = Vec::new();
        loop {
            line.clear();
            match input.read_until(b'\n', &mut line) {
                Ok(0) | Err(_) => break,
                Ok(_) => {
                    if line.last() == Some(&b'\n') {
                        line.pop();
                    }
                    if line.last() == Some(&b'\r') {
                        line.pop();
                    }
                    if lines.send((name, String::from_utf8_lossy(&line).to_string())).is_err() {
                        break;
                    }
                }
            }
        }
    }))
}

/**
 * Runs the command of the event `name` (the name of its env var), `paths` go to its stdin.
 * Ok(None): the event is not defined. Ok(Some(code)): the exit code of the command.
 */
fn fire(name: &str, event: &str, root: &Path, paths: &[String]) -> Result<Option<i32>, String> {
    let Some(command) = env(name) else {
        return Ok(None);
    };
    let frame = format!("==== {name}=\"{command}\" ===");
    let mut out = std::io::stdout().lock();
    let show = |out: &mut std::io::StdoutLock, text: &str| {
        let _ = writeln!(out, "{text}");
        let _ = out.flush();
    };
    show(&mut out, &format!("{frame} start ==="));

    // the value is parsed by the shell; the paths never are: they only travel through stdin
    let child = Command::new("/bin/sh")
        .arg("-c")
        .arg(&command)
        // no current_dir: the command runs where "gitz add" was run
        .env("GITZ_EVENT", event)
        .env("GITZ_ROOT", root)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn();
    let mut child = match child {
        Ok(child) => child,
        Err(e) => {
            show(&mut out, &format!("{frame} end ==="));
            return Err(format!("{name}: can't run /bin/sh for >{command}<: {e}"));
        }
    };

    // The list is written from its own thread: a command which prints a lot before it reads
    // would otherwise block. A command which never reads closes the pipe: not an error.
    let writer = child.stdin.take().map(|mut stdin| {
        let list: String = paths.iter().map(|path| format!("{path}\n")).collect();
        std::thread::spawn(move || {
            let _ = stdin.write_all(list.as_bytes());
        })
    });

    let (sender, lines) = mpsc::channel();
    let readers = [
        reader(child.stdout.take(), "stdout", sender.clone()),
        reader(child.stderr.take(), "stderr", sender),
    ];
    for (stream, line) in lines {
        show(&mut out, &format!("{stream}: {line}"));
    }
    for handle in readers.into_iter().flatten() {
        let _ = handle.join();
    }
    if let Some(writer) = writer {
        let _ = writer.join();
    }
    let status = child.wait().map_err(|e| format!("{name}: can't wait for >{command}<: {e}"))?;
    show(&mut out, &format!("{frame} end ==="));

    let code = status.code().unwrap_or_else(|| 128 + status.signal().unwrap_or(0));
    Ok(Some(code))
}

// after "gitz add": paths = the files which were added, relative to the root
pub fn add(root: &Path, paths: &[String]) -> Result<Option<i32>, String> {
    fire(ENV_ADD, "ADD", root, paths)
}
