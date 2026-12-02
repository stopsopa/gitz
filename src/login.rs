/**
 * "Will the key be in the ssh-agent again after a restart?": a part of "gitz status".
 *
 * A key loaded with ssh-add lives in the memory of the agent, and the agent starts empty after
 * every login. What brings the key back depends on the system:
 *
 *   macOS   The passphrase of a key can be stored in the Keychain
 *           (/usr/bin/ssh-add --apple-use-keychain <private key>), and
 *           "/usr/bin/ssh-add --apple-load-keychain" loads every such key without asking.
 *           Whether the key is stored there CAN be checked, and only one way is reliable: the
 *           items are not visible to the "security" command, so gitz asks ssh-add itself. It
 *           starts a throwaway ssh-agent on its own socket, lets "--apple-load-keychain" load
 *           into it, looks at what arrived and stops that agent. The agent of the user is not
 *           touched.
 *
 *   Linux   There is no such common place: every desktop does it its own way (GNOME Keyring,
 *           KDE Wallet, the program "keychain", a line in ~/.profile). gitz can't check it and
 *           says so.
 *
 * On both: the startup files of the shell are searched for a line with ssh-add, because even a
 * passphrase stored in the Keychain loads nothing until something runs ssh-add after the login.
 *
 * Nothing here changes the exit code of "gitz status": it is about the next restart, not about
 * what works now.
 */
use std::fs;
use std::os::unix::fs::DirBuilderExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use crate::crypto::{self, KeyRef};
use crate::util::{green_out, home, red_out, yellow_out};

// false: "gitz status" doesn't look at the next restart at all (on macOS the check reads the Keychain)
pub const ENV_CHECK: &str = "GITZ_CHECK_RESTART";

const APPLE_SSH_ADD: &str = "/usr/bin/ssh-add";

// files a login reads, in zsh and in bash
const STARTUP: [&str; 6] = [".zprofile", ".zshrc", ".zlogin", ".bash_profile", ".bashrc", ".profile"];

struct Throwaway {
    dir: PathBuf,
    agent: std::process::Child,
}

impl Drop for Throwaway {
    fn drop(&mut self) {
        let _ = self.agent.kill();
        let _ = self.agent.wait();
        let _ = fs::remove_dir_all(&self.dir);
    }
}

fn quiet(program: &str, args: &[&str], socket: &Path) -> Option<(bool, String)> {
    let out = Command::new(program)
        .args(args)
        .env("SSH_AUTH_SOCK", socket)
        // nothing may ask: no terminal, no window
        .env_remove("SSH_ASKPASS")
        .env_remove("DISPLAY")
        .stdin(Stdio::null())
        .output()
        .ok()?;
    let mut text = String::from_utf8_lossy(&out.stdout).to_string();
    text.push_str(&String::from_utf8_lossy(&out.stderr));
    Some((out.status.success(), text))
}

/**
 * macOS: (fingerprint, path of the private key file) of every key whose passphrase is in the
 * Keychain. None: it could not be found out.
 */
fn keychain_keys() -> Option<Vec<(String, String)>> {
    if !Path::new(APPLE_SSH_ADD).is_file() {
        return None;
    }
    // a short path: the path of a unix socket is limited to about 100 characters
    let dir = PathBuf::from(format!("/tmp/gitz-{}-{}", std::process::id(), std::time::UNIX_EPOCH.elapsed().ok()?.subsec_nanos()));
    fs::DirBuilder::new().mode(0o700).create(&dir).ok()?;
    let socket = dir.join("agent.sock");
    let agent = Command::new("ssh-agent")
        .arg("-D")
        .arg("-a")
        .arg(&socket)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn();
    let agent = match agent {
        Ok(agent) => agent,
        Err(_) => {
            let _ = fs::remove_dir_all(&dir);
            return None;
        }
    };
    let throwaway = Throwaway { dir, agent };

    let started = Instant::now();
    while !socket.exists() {
        if started.elapsed() > Duration::from_secs(3) {
            return None;
        }
        std::thread::sleep(Duration::from_millis(20));
    }

    // "Identity added: <path> (<comment>)" for each key of the Keychain
    let (_, loaded) = quiet(APPLE_SSH_ADD, &["--apple-load-keychain"], &socket)?;
    let (_, listed) = quiet("ssh-add", &["-l", "-E", "sha256"], &socket)?;
    drop(throwaway);

    let fingerprints: Vec<String> = listed
        .lines()
        .filter_map(|line| line.split_whitespace().nth(1))
        .filter(|word| word.starts_with("SHA256:"))
        .map(str::to_string)
        .collect();
    let mut keys = Vec::new();
    for line in loaded.lines() {
        let Some(rest) = line.strip_prefix("Identity added: ") else { continue };
        let path = rest.rsplit_once(" (").map(|(path, _)| path).unwrap_or(rest);
        if let Ok(key) = crypto::key_from("keychain", path) {
            if fingerprints.contains(&key.fingerprint) {
                keys.push((key.fingerprint, path.to_string()));
            }
        }
    }
    // a key which was loaded but whose file can't be read any more: still stored
    for fingerprint in fingerprints {
        if !keys.iter().any(|(f, _)| *f == fingerprint) {
            keys.push((fingerprint, String::new()));
        }
    }
    Some(keys)
}

// "~/.zprofile:12" of every line of a startup file which runs ssh-add
fn startup_lines() -> Vec<String> {
    let Some(home) = home() else { return Vec::new() };
    let mut found = Vec::new();
    for name in STARTUP {
        let Ok(text) = fs::read_to_string(home.join(name)) else { continue };
        for (i, line) in text.lines().enumerate() {
            let line = line.trim();
            if !line.starts_with('#') && line.contains("ssh-add") {
                found.push(format!("~/{name}:{}", i + 1));
            }
        }
    }
    found
}

fn private_path(key: &KeyRef) -> String {
    key.private.clone().unwrap_or_else(|| "<the private key file of that key>".to_string())
}

fn startup_part(command: &str) -> Vec<String> {
    let lines = startup_lines();
    if lines.is_empty() {
        vec![
            "no startup file of your shell runs ssh-add: as far as gitz can see, nothing loads the key after a login. Add this line to".to_string(),
            "~/.zprofile (zsh) or ~/.bash_profile (bash):".to_string(),
            format!("    {command}"),
        ]
    } else {
        vec![
            format!("a startup file of your shell runs ssh-add ({}): check that it is this line, or add it:", lines.join(", ")),
            format!("    {command}"),
        ]
    }
}

/**
 * The lines of "gitz status" about the next restart. key: the key of GITZ_SSH_KEY.
 * The first line has a mark: ok (green), no (red), ?? (it can't be known).
 */
pub fn report(key: &KeyRef) -> Vec<String> {
    let mut out = Vec::new();
    let indent = "       ";

    if cfg!(target_os = "macos") {
        // a key without a passphrase has nothing to store: ssh-add loads it without asking
        if key.private.as_deref().and_then(crypto::private_key_has_passphrase) == Some(false) {
            out.push(format!("{} after a restart (macOS): this key has no passphrase, there is nothing to store in the Keychain", green_out("ok  ")));
            for line in startup_part(&format!("{APPLE_SSH_ADD} -q \"{}\"", private_path(key))) {
                out.push(format!("{indent}{line}"));
            }
            return out;
        }
        match keychain_keys() {
            Some(keys) => match keys.iter().find(|(fingerprint, _)| *fingerprint == key.fingerprint) {
                Some((_, path)) => {
                    let file = if path.is_empty() { String::new() } else { format!(" (for {path})") };
                    out.push(format!("{} after a restart (macOS): the passphrase of this key is in the Keychain{file}", green_out("ok  ")));
                    out.push(format!("{indent}checked by loading the keys of the Keychain into a throwaway ssh-agent"));
                    for line in startup_part(&format!("{APPLE_SSH_ADD} -q --apple-load-keychain")) {
                        out.push(format!("{indent}{line}"));
                    }
                }
                None => {
                    out.push(format!(
                        "{} after a restart (macOS): the passphrase of this key is NOT in the Keychain: the key has to be loaded by hand after every restart",
                        red_out("no  ")
                    ));
                    out.push(format!("{indent}store it once (it asks for the passphrase):"));
                    out.push(format!("{indent}    {APPLE_SSH_ADD} --apple-use-keychain \"{}\"", private_path(key)));
                    for line in startup_part(&format!("{APPLE_SSH_ADD} -q --apple-load-keychain")) {
                        out.push(format!("{indent}{line}"));
                    }
                }
            },
            None => {
                out.push(format!("{} after a restart (macOS): could not check the Keychain ({APPLE_SSH_ADD} or ssh-agent can't be started)", yellow_out("??  ")));
                out.push(format!("{indent}to store the passphrase of the key there:"));
                out.push(format!("{indent}    {APPLE_SSH_ADD} --apple-use-keychain \"{}\"", private_path(key)));
            }
        }
        return out;
    }

    // Linux and everything else
    out.push(format!(
        "{} after a restart: gitz can't check it on this system: nothing common records which keys an ssh-agent gets after a login",
        yellow_out("??  ")
    ));
    if std::env::var("SSH_AUTH_SOCK").is_ok_and(|socket| socket.contains("keyring")) {
        out.push(format!("{indent}the ssh-agent of this session is GNOME Keyring: it can remember the passphrase (the box in its window)"));
        out.push(format!("{indent}and then loads the key by itself when it is first used"));
    }
    for line in startup_part(&format!("ssh-add -q \"{}\"       (asks for the passphrase once per login)", private_path(key))) {
        out.push(format!("{indent}{line}"));
    }
    out.push(format!("{indent}without typing it at every login: the program \"keychain\", or the key wallet of your desktop"));
    out
}
