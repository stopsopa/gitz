/**
 * What git calls: the place where files are really encrypted and decrypted.
 *
 *   gitz filter-process     clean + smudge for all files of one git command, one process
 *                           (git's "long running filter process" protocol, version 2)
 *   gitz clean <path>       the same for one file, stdin -> stdout (git uses it only when the
 *   gitz smudge <path>      process above is not configured; handy to try by hand)
 *   gitz textconv <file>    for "git diff": the file decrypted when it is encrypted
 *   gitz merge %O %A %B %L %P    merge driver: decrypt the three versions, merge, encrypt
 *
 * EVERY file of the repository comes through clean and smudge ("* filter=gitz"), gitz decides:
 *
 *   clean (git add: working directory -> git)
 *     already encrypted content        passed as it is
 *     path on the list of gitz.sh      encrypted (the stored version is given to the library as
 *                                      "previous": only the edited lines change)
 *     path in GITZ_ENV of gitz.sh      its VALUES are encrypted (envcrypt.rs): the variables
 *                                      matched by the mask, and ## comments. The rest of the
 *                                      file is stored as it is
 *     not on the list, but the stored  REFUSED: a file must not silently go from encrypted to
 *     version is encrypted             plain (line deleted from gitz.sh, file renamed).
 *                                      Only "gitz remove" allows it
 *     anything else                    passed as it is
 *
 *   smudge (checkout: git -> working directory)
 *     encrypted content                decrypted
 *     path in GITZ_ENV of gitz.sh      its encrypted values are decrypted
 *     anything else                    passed as it is
 *
 * The key is needed only where something is really encrypted or decrypted. A file which is not
 * listed and not encrypted passes without it: when the filter fails during a checkout / restore,
 * git has already deleted the old file, so a needless failure costs the user that file.
 *
 * A misconfigured gitz stops git here (the filter is "required", so the git command fails):
 *   GITZ_SSH_KEY not defined, its key not in the ssh-agent   every file to encrypt / decrypt fails
 *   gitz.sh is broken                                        every file fails: it can't be known
 *                                                            which ones are listed
 */
use std::collections::HashSet;
use std::fs;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};

use crate::config::{self, EnvConfig, CONFIG};
use crate::crypto::{self, KeyRef};
use crate::envcrypt::{self, Mode};
use crate::repo::{CatFile, Repo};
use crate::util::run;

pub struct Engine {
    repo: Repo,
    // the list of gitz.sh, read once
    list: Option<Result<HashSet<String>, String>>,
    // GITZ_ENV and GITZ_MASK of gitz.sh, read once
    env: Option<Result<EnvConfig, String>>,
    key: Option<Result<KeyRef, String>>,
    // the password of GITZ_ENV (a signature of the agent), asked once
    password: Option<Result<String, String>>,
    allowed_plain: Option<HashSet<String>>,
    cat: Option<CatFile>,
}

impl Engine {
    pub fn new(repo: Repo) -> Engine {
        Engine {
            repo,
            list: None,
            env: None,
            key: None,
            password: None,
            allowed_plain: None,
            cat: None,
        }
    }

    /**
     * The list: gitz.sh of the working directory. When the file is not there, the staged one:
     * during a checkout git removes a file before it writes its new version, and at that moment
     * "no gitz.sh" must not mean "nothing is listed".
     */
    fn list(&mut self) -> Result<&HashSet<String>, String> {
        if self.list.is_none() {
            let loaded = match config::load(&self.repo.root) {
                Ok(Some(list)) => Ok(list),
                Ok(None) => match self.blob(&format!(":{CONFIG}")) {
                    Ok(Some(text)) => config::parse(&String::from_utf8_lossy(&text)).map_err(|e| format!("{CONFIG} (staged): {e}")),
                    Ok(None) => Ok(Vec::new()),
                    Err(e) => Err(e),
                },
                Err(e) => Err(e),
            };
            self.list = Some(loaded.map(|list| list.into_iter().collect()));
        }
        self.list.as_ref().expect("just set").as_ref().map_err(|e| e.clone())
    }

    // GITZ_ENV and GITZ_MASK, from the same gitz.sh as the list (working directory, else staged)
    fn env(&mut self) -> Result<EnvConfig, String> {
        if self.env.is_none() {
            let loaded = if self.repo.root.join(CONFIG).exists() {
                config::load_env(&self.repo.root)
            } else {
                match self.blob(&format!(":{CONFIG}")) {
                    Ok(Some(text)) => config::parse_env(&String::from_utf8_lossy(&text)).map_err(|e| format!("{CONFIG} (staged): {e}")),
                    Ok(None) => Ok(EnvConfig::default()),
                    Err(e) => Err(e),
                }
            };
            self.env = Some(loaded);
        }
        self.env.clone().expect("just set")
    }

    fn password(&mut self) -> Result<String, String> {
        self.password
            .get_or_insert_with(|| crypto::env_password(&crypto::env_key()?))
            .clone()
    }

    /**
     * A file of GITZ_ENV on its way into git: the values matched by the mask are encrypted.
     * Nothing to encrypt (already encrypted values, e.g. a clone before "gitz init", or no
     * variable matched): passed as it is, and the key is not needed.
     */
    fn clean_env(&mut self, path: &str, input: &[u8], mask: &str) -> Result<Vec<u8>, String> {
        let text = std::str::from_utf8(input)
            .map_err(|_| format!(">{path}< is in GITZ_ENV of {CONFIG} but it is not a text file (UTF-8)"))?;
        if envcrypt::plain_names(text, mask).map_err(|e| format!(">{path}<: {e}"))?.is_empty() {
            return Ok(input.to_vec());
        }
        let password = self.password()?;
        envcrypt::process(Mode::Encrypt, text, mask, &password)
            .map(String::into_bytes)
            .map_err(|e| format!(">{path}<: {e}"))
    }

    // A file of GITZ_ENV on its way out of git: its encrypted values are decrypted.
    fn smudge_env(&mut self, path: &str, input: &[u8], mask: &str) -> Result<Vec<u8>, String> {
        let Ok(text) = std::str::from_utf8(input) else {
            return Ok(input.to_vec());
        };
        if !envcrypt::has_encrypted(text) {
            return Ok(input.to_vec());
        }
        let password = self.password()?;
        envcrypt::process(Mode::Decrypt, text, mask, &password)
            .map(String::into_bytes)
            .map_err(|e| format!(">{path}<: {e}"))
    }

    fn blob(&mut self, object: &str) -> Result<Option<Vec<u8>>, String> {
        if self.cat.is_none() {
            self.cat = Some(CatFile::start(&self.repo.root)?);
        }
        self.cat.as_mut().expect("just started").blob(object)
    }

    // the key, proven to work (a signature of the agent), asked once
    fn key(&mut self) -> Result<KeyRef, String> {
        self.key
            .get_or_insert_with(|| {
                let key = crypto::env_key()?;
                crypto::check_agent(&key)?;
                Ok(key)
            })
            .clone()
    }

    /**
     * The encrypted version of the file which git has now: the staged one, else the one of the
     * last commit. None: git has no encrypted version of it.
     * The last commit is asked also when the staged version is plain: a file which was staged
     * plain around the filter goes back to exactly the committed version, and a file which
     * left the list is still recognized as "stored encrypted".
     */
    fn stored(&mut self, path: &str) -> Result<Option<Vec<u8>>, String> {
        for object in [format!(":{path}"), format!("HEAD:{path}")] {
            if let Some(blob) = self.blob(&object)? {
                if crypto::is_encrypted(&blob) {
                    return Ok(Some(blob));
                }
            }
        }
        Ok(None)
    }

    pub fn clean(&mut self, path: &str, input: &[u8]) -> Result<Vec<u8>, String> {
        // the list itself is never encrypted and can always be staged (also to repair it)
        if path == CONFIG {
            return Ok(input.to_vec());
        }
        // a broken gitz.sh stops everything
        let listed = self.list()?.contains(path);
        let env = self.env()?;
        if env.files.iter().any(|file| file == path) {
            return self.clean_env(path, input, &env.mask);
        }
        // e.g. a clone before "gitz init": the working directory has the stored (encrypted) file
        if crypto::is_encrypted(input) {
            return Ok(input.to_vec());
        }
        let stored = self.stored(path)?;
        if listed {
            let key = self.key()?;
            return crypto::encrypt(input, &key, stored.as_deref()).map_err(|e| format!(">{path}<: {e}"));
        }
        if stored.is_some() {
            if self.allowed_plain.is_none() {
                self.allowed_plain = Some(self.repo.allowed_plain());
            }
            if !self.allowed_plain.as_ref().is_some_and(|allowed| allowed.contains(path)) {
                return Err(format!(
                    ">{path}< is stored encrypted, but it is not on the list of {CONFIG}: refusing to store it plain.\n  to keep it encrypted:      gitz add \"{path}\"\n  to store it plain again:   gitz remove \"{path}\""
                ));
            }
        }
        Ok(input.to_vec())
    }

    pub fn smudge(&mut self, path: &str, input: &[u8]) -> Result<Vec<u8>, String> {
        // gitz.sh is being written to the working directory: this is the list from now on
        if path == CONFIG {
            self.list = Some(
                config::parse(&String::from_utf8_lossy(input))
                    .map(|list| list.into_iter().collect())
                    .map_err(|e| format!("{CONFIG}: {e}")),
            );
            self.env = Some(config::parse_env(&String::from_utf8_lossy(input)).map_err(|e| format!("{CONFIG}: {e}")));
            return Ok(input.to_vec());
        }
        // a broken gitz.sh stops everything
        self.list()?;
        let env = self.env()?;
        if env.files.iter().any(|file| file == path) {
            return self.smudge_env(path, input, &env.mask);
        }
        if !crypto::is_encrypted(input) {
            return Ok(input.to_vec());
        }
        let key = self.key()?;
        crypto::decrypt(input, &key).map_err(|e| format!(">{path}<: {e}"))
    }
}

fn read_stdin() -> Result<Vec<u8>, String> {
    let mut input = Vec::new();
    std::io::stdin()
        .lock()
        .read_to_end(&mut input)
        .map_err(|e| format!("can't read stdin: {e}"))?;
    Ok(input)
}

fn write_stdout(data: &[u8]) -> Result<(), String> {
    let mut out = std::io::stdout().lock();
    out.write_all(data)
        .and_then(|_| out.flush())
        .map_err(|e| format!("can't write stdout: {e}"))
}

// gitz clean <path> | gitz smudge <path>
pub fn one(command: &str, args: &[String]) -> Result<i32, String> {
    let [path] = args else {
        return Err(format!("usage: gitz {command} <path of the file in the repository> < input > output"));
    };
    let mut engine = Engine::new(Repo::find()?);
    let input = read_stdin()?;
    let output = if command == "clean" {
        engine.clean(path, &input)?
    } else {
        engine.smudge(path, &input)?
    };
    write_stdout(&output)?;
    Ok(0)
}

// ------------------------------------------------------------------------- filter-process

// biggest content of one packet (65520 - the 4 characters of its length)
const PACKET: usize = 65516;

enum Packet {
    Data(Vec<u8>),
    Flush,
    // git closed the pipe
    End,
}

fn read_packet(input: &mut impl Read) -> Result<Packet, String> {
    let mut head = [0u8; 4];
    let mut got = 0;
    while got < 4 {
        match input.read(&mut head[got..]) {
            Ok(0) if got == 0 => return Ok(Packet::End),
            Ok(0) => return Err("git closed the pipe in the middle of a packet".to_string()),
            Ok(n) => got += n,
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => {}
            Err(e) => return Err(format!("can't read from git: {e}")),
        }
    }
    let length = std::str::from_utf8(&head)
        .ok()
        .and_then(|h| usize::from_str_radix(h, 16).ok())
        .ok_or_else(|| format!("not a packet of git: >{}<", String::from_utf8_lossy(&head)))?;
    if length == 0 {
        return Ok(Packet::Flush);
    }
    if length < 4 {
        return Err(format!("packet of git with length >{length}<"));
    }
    let mut data = vec![0u8; length - 4];
    input
        .read_exact(&mut data)
        .map_err(|e| format!("can't read from git: {e}"))?;
    Ok(Packet::Data(data))
}

// lines until the flush packet, without their new line. None: git closed the pipe
fn read_lines(input: &mut impl Read) -> Result<Option<Vec<String>>, String> {
    let mut lines = Vec::new();
    loop {
        match read_packet(input)? {
            Packet::Data(data) => lines.push(String::from_utf8_lossy(&data).trim_end_matches('\n').to_string()),
            Packet::Flush => return Ok(Some(lines)),
            Packet::End => return Ok(None),
        }
    }
}

fn read_content(input: &mut impl Read) -> Result<Vec<u8>, String> {
    let mut content = Vec::new();
    loop {
        match read_packet(input)? {
            Packet::Data(data) => content.extend_from_slice(&data),
            Packet::Flush => return Ok(content),
            Packet::End => return Err("git closed the pipe in the middle of a file".to_string()),
        }
    }
}

fn write_data(out: &mut impl Write, data: &[u8]) -> std::io::Result<()> {
    for chunk in data.chunks(PACKET) {
        out.write_all(format!("{:04x}", chunk.len() + 4).as_bytes())?;
        out.write_all(chunk)?;
    }
    Ok(())
}

fn write_line(out: &mut impl Write, line: &str) -> std::io::Result<()> {
    write_data(out, format!("{line}\n").as_bytes())
}

fn flush(out: &mut impl Write) -> std::io::Result<()> {
    out.write_all(b"0000")?;
    out.flush()
}

/**
 * gitz filter-process: git starts it once for a command and sends every file through it.
 *
 *   git:  git-filter-client, version=2, flush          gitz: git-filter-server, version=2, flush
 *   git:  capability=clean, capability=smudge, ...     gitz: capability=clean, capability=smudge, flush
 *   then for each file:
 *   git:  command=clean|smudge, pathname=<path>, flush, the content, flush
 *   gitz: status=success, flush, the content, flush, flush        (or: status=error, flush)
 */
pub fn process() -> Result<i32, String> {
    let mut input = std::io::stdin().lock();
    let mut out = std::io::stdout().lock();
    let io = |e: std::io::Error| format!("can't write to git: {e}");

    let hello = read_lines(&mut input)?.unwrap_or_default();
    if hello.first().map(String::as_str) != Some("git-filter-client") || !hello.iter().any(|l| l == "version=2") {
        return Err(format!(
            "gitz filter-process is started by git (filter.gitz.process), not by hand; got >{}<",
            hello.join(" ")
        ));
    }
    write_line(&mut out, "git-filter-server").map_err(io)?;
    write_line(&mut out, "version=2").map_err(io)?;
    flush(&mut out).map_err(io)?;

    let offered = read_lines(&mut input)?.unwrap_or_default();
    for capability in ["capability=clean", "capability=smudge"] {
        if offered.iter().any(|l| l == capability) {
            write_line(&mut out, capability).map_err(io)?;
        }
    }
    flush(&mut out).map_err(io)?;

    let mut engine = Engine::new(Repo::find()?);
    // the same reason of a failure is printed once, not for each of a thousand files
    let mut said = HashSet::new();

    while let Some(header) = read_lines(&mut input)? {
        let value = |name: &str| {
            header
                .iter()
                .find_map(|l| l.strip_prefix(name).and_then(|rest| rest.strip_prefix('=')))
                .unwrap_or_default()
                .to_string()
        };
        let command = value("command");
        let path = value("pathname");
        let content = read_content(&mut input)?;

        let result = match command.as_str() {
            "clean" => engine.clean(&path, &content),
            "smudge" => engine.smudge(&path, &content),
            other => Err(format!("unknown command >{other}< of git")),
        };
        match result {
            Ok(output) => {
                write_line(&mut out, "status=success").map_err(io)?;
                flush(&mut out).map_err(io)?;
                write_data(&mut out, &output).map_err(io)?;
                flush(&mut out).map_err(io)?;
                // an empty list: the status stays "success"
                flush(&mut out).map_err(io)?;
            }
            Err(e) => {
                if said.insert(e.clone()) {
                    eprintln!("gitz error ({command}): {e}");
                }
                write_line(&mut out, "status=error").map_err(io)?;
                flush(&mut out).map_err(io)?;
            }
        }
    }
    Ok(0)
}

// ------------------------------------------------------------------------- textconv

/**
 * gitz textconv <file>: what "git diff" shows for a listed file.
 * git hands over a stored version already through the smudge filter (decrypted), so normally
 * there is nothing left to do here. What makes the diff readable is the attribute "diff=gitz"
 * itself: without a textconv git compares the stored (encrypted) versions.
 * A file which is still encrypted (no filter in this clone) is decrypted here.
 *
 * A file of GITZ_ENV: git gives its stored version as it is, with encrypted values, and for a
 * diff of the working directory it runs the clean filter on the working file first. So both
 * sides arrive with encrypted values and are decrypted here. Only the content is given, no
 * path: every "securenv:" value in it is decrypted, the mask is not needed for that.
 */
pub fn textconv(args: &[String]) -> Result<i32, String> {
    let [file] = args else {
        return Err("usage: gitz textconv <file>".to_string());
    };
    let content = fs::read(file).map_err(|e| format!("can't read >{file}<: {e}"))?;
    if !crypto::is_encrypted(&content) {
        let values = std::str::from_utf8(&content).ok().filter(|text| envcrypt::has_encrypted(text));
        let Some(text) = values else {
            write_stdout(&content)?;
            return Ok(0);
        };
        match crypto::env_key().and_then(|key| crypto::env_password(&key)).and_then(|password| envcrypt::decrypt_all(text, &password)) {
            Ok(plain) => write_stdout(plain.as_bytes())?,
            // a diff is only looked at: the encrypted values are shown instead of failing the command
            Err(e) => {
                eprintln!("gitz: a file is shown with encrypted values, they can't be decrypted: {e}");
                write_stdout(&content)?;
            }
        }
        return Ok(0);
    }
    match crypto::env_key().and_then(|key| crypto::decrypt(&content, &key)) {
        Ok(plain) => write_stdout(&plain)?,
        // a diff is only looked at: the encrypted text is shown instead of failing the command
        Err(e) => {
            eprintln!("gitz: a file is shown encrypted, it can't be decrypted: {e}");
            write_stdout(&content)?;
        }
    }
    Ok(0)
}

// ------------------------------------------------------------------------- merge

struct TempDir(PathBuf);

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

/**
 * gitz merge %O %A %B %L %P: git gives three files with the versions as they are stored
 * (encrypted): %O the common ancestor, %A ours, %B theirs. The result has to be written to %A,
 * in the stored form again. Exit code 0: merged, 1: conflicts (the markers are in the file).
 *
 * The plain versions exist only in a directory inside .git, removed at the end.
 */
pub fn merge(args: &[String]) -> Result<i32, String> {
    let [base, ours, theirs, marker_size, path] = args else {
        return Err("usage: gitz merge %O %A %B %L %P   (called by git: merge.gitz.driver)".to_string());
    };
    let repo = Repo::find()?;
    let stored: Vec<Vec<u8>> = [ours, base, theirs]
        .iter()
        .map(|file| fs::read(file).map_err(|e| format!("can't read >{file}<: {e}")))
        .collect::<Result<_, _>>()?;
    let encrypted: Vec<bool> = stored.iter().map(|content| crypto::is_encrypted(content)).collect();

    if !encrypted.iter().any(|e| *e) {
        // nothing of gitz in this merge: the merge of git, on the files as they are
        let out = run(
            "git",
            &["merge-file", "-L", "ours", "-L", "base", "-L", "theirs", "--marker-size", marker_size, ours, base, theirs],
            None,
            None,
        )
        .map_err(|e| format!("can't run git merge-file: {e}"))?;
        return Ok(merge_code(out.code));
    }

    let key = crypto::env_key()?;
    let dir = TempDir(repo.git_path(&format!("gitz/merge-{}", std::process::id()))?);
    fs::create_dir_all(&dir.0).map_err(|e| format!("can't create >{}<: {e}", dir.0.display()))?;

    let names = ["ours", "base", "theirs"];
    for (i, content) in stored.iter().enumerate() {
        let plain = if encrypted[i] {
            crypto::decrypt(content, &key).map_err(|e| format!(">{path}< ({}): {e}", names[i]))?
        } else {
            content.clone()
        };
        let file = dir.0.join(names[i]);
        fs::write(&file, plain).map_err(|e| format!("can't write >{}<: {e}", file.display()))?;
    }

    let file = |name: &str| dir.0.join(name).display().to_string();
    let out = run(
        "git",
        &[
            "merge-file".to_string(),
            "-L".to_string(),
            "ours".to_string(),
            "-L".to_string(),
            "base".to_string(),
            "-L".to_string(),
            "theirs".to_string(),
            "--marker-size".to_string(),
            marker_size.clone(),
            file("ours"),
            file("base"),
            file("theirs"),
        ],
        None,
        None,
    )
    .map_err(|e| format!("can't run git merge-file: {e}"))?;
    let code = merge_code(out.code);
    if code > 1 {
        return Err(format!("git merge-file failed for >{path}<: {}", out.stderr_text().trim()));
    }

    // the result (with conflict markers, when there are conflicts) is stored encrypted too:
    // "previous": ours when it was encrypted, else theirs, else the ancestor
    let merged = fs::read(Path::new(&file("ours"))).map_err(|e| format!("can't read the merged >{path}<: {e}"))?;
    let previous = [0, 2, 1].into_iter().find(|i| encrypted[*i]).map(|i| stored[i].as_slice());
    let result = crypto::encrypt(&merged, &key, previous).map_err(|e| format!(">{path}<: {e}"))?;
    fs::write(ours, result).map_err(|e| format!("can't write >{ours}<: {e}"))?;
    Ok(code)
}

// exit code of git merge-file: 0 merged, 1..127 number of conflicts, anything else an error
fn merge_code(code: Option<i32>) -> i32 {
    match code {
        Some(0) => 0,
        Some(n) if (1..=127).contains(&n) => 1,
        _ => 2,
    }
}
