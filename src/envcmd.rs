/**
 * GITZ_ENV: the commands "gitz encrypt" and "gitz decrypt", and what "gitz status" and
 * "gitz rekey" do about the pairs.
 *
 *   GITZ_ENV=(
 *       ".env::.env.enc"
 *   )
 *   GITZ_MASK="ENCODEMASK"          optional, ENCODEMASK is the default
 *
 *   gitz encrypt                    every pair: .env -> .env.enc
 *   gitz decrypt                    every pair: .env.enc -> .env
 *   gitz encrypt .env               only the pairs of the given files (either side names a pair)
 *   gitz decrypt conf/prod.env.enc
 *
 * It is another thing than GITZ_LIST. A file of GITZ_LIST is encrypted as a whole by git itself
 * (the filter). A pair of GITZ_ENV is two files: the plain one stays on this machine (keep it
 * out of git: .gitignore), the encrypted one is an ordinary file which is committed, readable
 * for everybody but for the values. How a value is encrypted: envcrypt.rs. The password:
 * crypto::env_password, made from the key of GITZ_SSH_KEY in the ssh-agent.
 *
 * Going from one file to the other is automatic, like for GITZ_LIST, but git has no filter
 * which could do it (they are two files), so the hooks of gitz do it:
 *
 *   git commit            pre-commit: the plain file changed -> the encrypted one is written
 *                         again and staged, it goes into that very commit (hook_encrypt)
 *   git pull / checkout   post-merge, post-checkout: the encrypted file changed -> the plain one
 *                         is written again. Never over changes of yours: when the plain file
 *                         has changes which were not committed yet, nothing is overwritten and
 *                         that is said (hook_decrypt)
 *   gitz init             in a new clone: the plain files which are missing are created
 *
 * The two commands are still there, to do it by hand at any time.
 *
 * .git/gitz/env-sync remembers, for every pair, the two files (their sha256) which were last
 * seen saying the same. A commit of something else then needs no key and no work: files which
 * are both as remembered are in sync.
 */
use std::fs;
use std::path::Path;

use crate::config::{self, EnvConfig, EnvPair, CONFIG};
use crate::crypto::{self, KeyRef};
use crate::envcrypt::{self, Mode};
use crate::repo::Repo;
use crate::util::{green_out, red_out, yellow_out};

// ------------------------------------------------------------------------- .git/gitz/env-sync

fn digest(text: &str) -> String {
    use sha2::{Digest, Sha256};
    Sha256::digest(text.as_bytes()).iter().map(|byte| format!("{byte:02x}")).collect()
}

// the line of one pair: "<sha256 of the plain file> <sha256 of the encrypted file>\t<plain path>"
fn sync_line(pair: &EnvPair, plain: &str, encrypted: &str) -> String {
    format!("{} {}\t{}", digest(plain), digest(encrypted), pair.plain)
}

// were exactly these two files already seen in sync
fn known_in_sync(repo: &Repo, pair: &EnvPair, plain: &str, encrypted: &str) -> bool {
    let line = sync_line(pair, plain, encrypted);
    repo.git_path("gitz/env-sync")
        .ok()
        .and_then(|file| fs::read_to_string(file).ok())
        .is_some_and(|text| text.lines().any(|l| l == line))
}

// these two files say the same: remembered (only to save work later, a failure here is no error)
fn remember(repo: &Repo, pair: &EnvPair, plain: &str, encrypted: &str) {
    let Ok(file) = repo.git_path("gitz/env-sync") else { return };
    let ending = format!("\t{}", pair.plain);
    let mut lines: Vec<String> = fs::read_to_string(&file)
        .unwrap_or_default()
        .lines()
        .filter(|l| !l.ends_with(&ending))
        .map(str::to_string)
        .collect();
    lines.push(sync_line(pair, plain, encrypted));
    if let Some(dir) = file.parent() {
        let _ = fs::create_dir_all(dir);
    }
    let _ = fs::write(&file, lines.join("\n") + "\n");
}

// A new file moved into its place. private: only the owner can read it (decrypted secrets)
fn write(path: &Path, content: &str, private: bool) -> Result<(), String> {
    use std::io::Write;

    let fail = |e: std::io::Error| format!("can't write >{}<: {e}", path.display());
    if let Some(parent) = path.parent().filter(|p| !p.as_os_str().is_empty()) {
        fs::create_dir_all(parent).map_err(fail)?;
    }
    let mut name = path.file_name().unwrap_or_default().to_os_string();
    name.push(format!(".gitz-{}.tmp", std::process::id()));
    let tmp = path.with_file_name(name);

    let mut options = fs::OpenOptions::new();
    options.write(true).create(true).truncate(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        if private {
            options.mode(0o600);
        }
    }
    #[cfg(not(unix))]
    let _ = private;

    options
        .open(&tmp)
        .and_then(|mut file| file.write_all(content.as_bytes()))
        .and_then(|_| fs::rename(&tmp, path))
        .map_err(|e| {
            let _ = fs::remove_file(&tmp);
            fail(e)
        })
}

// a file of a pair as text. Ok(None): it doesn't exist
fn read(root: &Path, path: &str) -> Result<Option<String>, String> {
    match fs::read(root.join(path)) {
        Ok(bytes) => String::from_utf8(bytes).map(Some).map_err(|_| format!(">{path}< is not a text file (UTF-8)")),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(format!("can't read >{path}<: {e}")),
    }
}

// no arguments: every pair. Arguments: the pairs they name, by the plain or by the encrypted file
fn selected(repo: &Repo, env: &EnvConfig, args: &[String]) -> Result<Vec<EnvPair>, String> {
    if args.is_empty() {
        return Ok(env.pairs.clone());
    }
    let cwd = std::env::current_dir().map_err(|e| format!("can't read the current directory: {e}"))?;
    let mut pairs: Vec<EnvPair> = Vec::new();
    for arg in args {
        // as written in gitz.sh first, then as a path relative to the current directory
        let named = |path: &str| env.pairs.iter().find(|pair| pair.plain == path || pair.encrypted == path);
        let pair = match named(arg) {
            Some(pair) => pair,
            None => {
                let path = crate::commands::in_repo(repo, &cwd, arg)?;
                named(&path).ok_or_else(|| format!(">{path}< is not in a pair of GITZ_ENV of {CONFIG}"))?
            }
        };
        if !pairs.contains(pair) {
            pairs.push(pair.clone());
        }
    }
    Ok(pairs)
}

/**
 * The plain file of a pair holds secrets and must not get into git as it is. Lines to print
 * when git tracks it and it is not on GITZ_LIST (there it would be stored encrypted).
 */
fn plain_in_git(repo: &Repo, pairs: &[EnvPair]) -> Vec<String> {
    let index = repo.index().unwrap_or_default();
    let list = config::load(&repo.root).ok().flatten().unwrap_or_default();
    pairs
        .iter()
        .filter(|pair| index.contains_key(&pair.plain) && !list.contains(&pair.plain))
        .map(|pair| {
            format!(
                "warning: {} is tracked by git PLAIN, with its secrets: only {} is meant to be committed\n  take it out of git and ignore it: git rm --cached \"{}\" && echo \"/{}\" >> .gitignore",
                pair.plain, pair.encrypted, pair.plain, pair.plain
            )
        })
        .collect()
}

fn run(mode: Mode, args: &[String]) -> Result<i32, String> {
    let (verb, done) = match mode {
        Mode::Encrypt => ("encrypt", "encrypted"),
        Mode::Decrypt => ("decrypt", "decrypted"),
    };
    if args.iter().any(|a| a.starts_with('-')) {
        return Err(format!("usage: gitz {verb} [<file>...]   (no file: every pair of GITZ_ENV of {CONFIG})"));
    }
    let repo = Repo::find()?;
    let env = config::load_env(&repo.root)?;
    if env.pairs.is_empty() {
        return Err(format!(
            "nothing is listed in GITZ_ENV of {CONFIG}: add the pairs \"plain file::encrypted file\" there, e.g.\n    GITZ_ENV=(\n        \".env::.env.enc\"\n    )"
        ));
    }
    let pairs = selected(&repo, &env, args)?;
    let key = crypto::env_key()?;
    let password = crypto::env_password(&key)?;

    // everything is prepared first: one file which fails and nothing is written
    let mut prepared: Vec<(&str, &str, String)> = Vec::new();
    for pair in &pairs {
        let (from, to) = match mode {
            Mode::Encrypt => (&pair.plain, &pair.encrypted),
            Mode::Decrypt => (&pair.encrypted, &pair.plain),
        };
        let content = read(&repo.root, from)?.ok_or_else(|| {
            let other = if mode == Mode::Encrypt { "decrypt" } else { "encrypt" };
            format!(">{from}< doesn't exist, there is nothing to {verb} (GITZ_ENV: {} <-> {}; the other direction: gitz {other})", pair.plain, pair.encrypted)
        })?;
        let out = envcrypt::process(mode, &content, &env.mask, &password)
            .map_err(|e| format!(">{from}<: {e}\n  ({} is {}, mask var: {})", key.name, key.fingerprint, env.mask))?;
        prepared.push((from, to, out));
    }
    for (from, to, out) in &prepared {
        if read(&repo.root, to).ok().flatten().as_deref() == Some(out.as_str()) {
            println!("not changed: {from} -> {to}");
            continue;
        }
        write(&repo.root.join(to), out, mode == Mode::Decrypt)?;
        println!("{}", green_out(&format!("{done}: {from} -> {to}")));
    }
    // both files of every pair say the same now
    for pair in &pairs {
        if let (Ok(Some(plain)), Ok(Some(encrypted))) = (read(&repo.root, &pair.plain), read(&repo.root, &pair.encrypted)) {
            remember(&repo, pair, &plain, &encrypted);
        }
    }
    for line in plain_in_git(&repo, &pairs) {
        println!("{}", yellow_out(&line));
    }
    Ok(0)
}

pub fn encrypt(args: &[String]) -> Result<i32, String> {
    run(Mode::Encrypt, args)
}

pub fn decrypt(args: &[String]) -> Result<i32, String> {
    run(Mode::Decrypt, args)
}

// ------------------------------------------------------------------------- automatic (hooks)

// the password of GITZ_ENV, asked from the ssh-agent only when a pair really needs it, once
struct Password(Option<String>);

impl Password {
    fn get(&mut self) -> Result<&str, String> {
        if self.0.is_none() {
            self.0 = Some(crypto::env_password(&crypto::env_key()?)?);
        }
        Ok(self.0.as_deref().unwrap_or_default())
    }
}

// id of the staged version of a file, None: git doesn't have it staged
fn staged_id(repo: &Repo, path: &str) -> Option<String> {
    let line = repo.git(&["--literal-pathspecs", "ls-files", "-s", "--", path]).ok()?;
    line.split(' ').nth(1).map(str::to_string)
}

/**
 * pre-commit: every pair whose plain file exists gets its encrypted file brought up to date and
 * staged, so it is part of the commit which is being made. Returns the lines to print.
 *
 *   - files as remembered in .git/gitz/env-sync: nothing to compute, no key needed. Only made
 *     sure that the encrypted file is staged as it is (somebody ran "gitz encrypt" and no git add)
 *   - else the plain file is encrypted: differs from the encrypted file -> written and staged
 *   - no plain file (a clone where it was not decrypted, CI): the pair is left alone
 *
 * Err: the commit has to be stopped (no key, a broken env file): a commit must not silently
 * go out with an encrypted file which is older than the plain one.
 *
 * One thing git doesn't allow: it decides whether there is anything to commit BEFORE it looks
 * at what this hook staged. A commit in which the encrypted file is the only change ends with
 * "nothing to commit", with the file staged: the same git commit run again takes it. Then the
 * last line returned says so (fine = false: to be shown as a note, not as a success).
 */
pub fn hook_encrypt(repo: &Repo) -> Result<Vec<(bool, String)>, String> {
    let env = config::load_env(&repo.root)?;
    let mut password = Password(None);
    let mut lines = Vec::new();
    // exit code 0: nothing is staged for this commit yet
    let nothing_staged = repo.ok(&["diff", "--cached", "--quiet"]);
    for pair in &env.pairs {
        let Some(plain) = read(&repo.root, &pair.plain)? else { continue };
        let current = read(&repo.root, &pair.encrypted)?;
        let known = current.as_deref().is_some_and(|encrypted| known_in_sync(repo, pair, &plain, encrypted));
        let mut written = false;
        if !known {
            let out = envcrypt::process(Mode::Encrypt, &plain, &env.mask, password.get()?)
                .map_err(|e| format!(">{}<: {e}", pair.plain))?;
            if current.as_deref() != Some(out.as_str()) {
                write(&repo.root.join(&pair.encrypted), &out, false)?;
                written = true;
            }
            remember(repo, pair, &plain, &out);
        }
        let before = staged_id(repo, &pair.encrypted);
        repo.git(&["--literal-pathspecs", "add", "--", &pair.encrypted])?;
        let staged = staged_id(repo, &pair.encrypted) != before;
        if written {
            lines.push((true, format!("encrypted and added to this commit: {} -> {}", pair.plain, pair.encrypted)));
        } else if staged {
            lines.push((true, format!("added to this commit: {} (it was not staged)", pair.encrypted)));
        }
    }
    if nothing_staged && !lines.is_empty() {
        lines.push((
            false,
            "nothing else is staged: if git says \"nothing to commit\" now (it decided before this hook ran), the encrypted file is staged: run the same git commit once more".to_string(),
        ));
    }
    Ok(lines)
}

/**
 * After a checkout or a pull (and in gitz init): the plain file of every pair follows its
 * encrypted file. Returns (fine, line to print): nothing can be stopped here, only said.
 *
 * from: the commit which was checked out before (post-checkout: its first argument, post-merge:
 * ORIG_HEAD), None: not known (gitz init).
 *
 *   - no plain file: it is created from the encrypted one
 *   - the encrypted file did not change in this checkout / pull: nothing, changes of the plain
 *     file wait for the next commit
 *   - it changed, and the plain file is what the old encrypted file said (no changes of yours):
 *     the plain file is written again
 *   - it changed, and the plain file has changes of yours: NOTHING is overwritten, a warning
 *     says the two ways out
 */
pub fn hook_decrypt(repo: &Repo, from: Option<&str>) -> Vec<(bool, String)> {
    let Ok(env) = config::load_env(&repo.root) else { return Vec::new() };
    let mut password = Password(None);
    let mut lines = Vec::new();
    for pair in &env.pairs {
        let Ok(Some(encrypted)) = read(&repo.root, &pair.encrypted) else { continue };
        match follow(repo, &env, pair, &encrypted, from, &mut password) {
            Ok(Some(line)) => lines.push(line),
            Ok(None) => {}
            Err(e) => lines.push((
                false,
                format!("GITZ_ENV: {} was not decrypted to {}: {e}\n  when it is solved: gitz decrypt", pair.encrypted, pair.plain),
            )),
        }
    }
    lines
}

// the encrypted file decrypted into the plain one, and the line which says so
fn decrypt_pair(repo: &Repo, env: &EnvConfig, pair: &EnvPair, encrypted: &str, password: &mut Password) -> Result<Option<(bool, String)>, String> {
    let plain = envcrypt::process(Mode::Decrypt, encrypted, &env.mask, password.get()?)?;
    write(&repo.root.join(&pair.plain), &plain, true)?;
    remember(repo, pair, &plain, encrypted);
    Ok(Some((true, format!("decrypted: {} -> {} (GITZ_ENV)", pair.encrypted, pair.plain))))
}

// one pair of hook_decrypt
fn follow(
    repo: &Repo,
    env: &EnvConfig,
    pair: &EnvPair,
    encrypted: &str,
    from: Option<&str>,
    password: &mut Password,
) -> Result<Option<(bool, String)>, String> {
    let Some(plain) = read(&repo.root, &pair.plain)? else {
        return decrypt_pair(repo, env, pair, encrypted, password);
    };
    if known_in_sync(repo, pair, &plain, encrypted) {
        return Ok(None);
    }
    // the encrypted file as it was before this checkout / pull
    let Some(from) = from else { return Ok(None) };
    let previous = repo
        .raw(&["cat-file", "blob", &format!("{from}:{}", pair.encrypted)], None)
        .ok()
        .filter(|out| out.success())
        .and_then(|out| String::from_utf8(out.stdout).ok());
    if previous.as_deref() == Some(encrypted) {
        return Ok(None);
    }
    let now = envcrypt::process(Mode::Encrypt, &plain, &env.mask, password.get()?)?;
    if now == encrypted {
        remember(repo, pair, &plain, encrypted);
        return Ok(None);
    }
    if previous.as_deref() == Some(now.as_str()) {
        return decrypt_pair(repo, env, pair, encrypted, password);
    }
    Ok(Some((
        false,
        format!(
            "GITZ_ENV: {enc} changed, and {plain} has changes of yours which are in no commit: {plain} was NOT overwritten\n  to keep yours (the next commit stores them):   gitz encrypt {plain}\n  to take the version which came from git:       gitz decrypt {plain}",
            enc = pair.encrypted,
            plain = pair.plain
        ),
    )))
}

// ------------------------------------------------------------------------- status

// one pair: is the encrypted file what "gitz encrypt" would write now
fn state(repo: &Repo, pair: &EnvPair, mask: &str, password: &Result<String, String>) -> String {
    let plain = read(&repo.root, &pair.plain);
    let encrypted = read(&repo.root, &pair.encrypted);
    match (plain, encrypted) {
        (Err(e), _) | (_, Err(e)) => red_out(&e),
        (Ok(None), Ok(None)) => "both files are missing".to_string(),
        (Ok(None), Ok(Some(_))) => format!("{} is missing  ->  gitz decrypt", pair.plain),
        (Ok(Some(_)), Ok(None)) => format!("{} is missing  ->  gitz encrypt", pair.encrypted),
        (Ok(Some(plain)), Ok(Some(encrypted))) => match password {
            Err(_) => "not compared (the key is needed)".to_string(),
            Ok(password) => match envcrypt::process(Mode::Encrypt, &plain, mask, password) {
                Ok(now) if now == encrypted => "in sync".to_string(),
                Ok(_) => yellow_out("DIFFERENT  ->  the next git commit encrypts it; by hand: gitz encrypt (your plain file is newer) or gitz decrypt (the encrypted one is)"),
                Err(e) => red_out(&e),
            },
        },
    }
}

/**
 * The part of "gitz status" about GITZ_ENV: every pair, and whether its two files say the same.
 * Nothing is printed when there are no pairs. It never changes the exit code of gitz status:
 * a plain file which is ahead of the encrypted one is the normal state while working.
 */
pub fn status(repo: &Repo, key: Option<&KeyRef>) {
    let env = match config::load_env(&repo.root) {
        Ok(env) if !env.pairs.is_empty() => env,
        _ => return,
    };
    println!();
    println!("GITZ_ENV: {} pair(s), plain file -> file with encrypted values (gitz encrypt / gitz decrypt), mask var: {}", env.pairs.len(), env.mask);
    let password = match key {
        Some(key) => crypto::env_password(key),
        None => Err(String::new()),
    };
    for pair in &env.pairs {
        println!("    {} -> {}   {}", pair.plain, pair.encrypted, state(repo, pair, &env.mask, &password));
    }
    for line in plain_in_git(repo, &env.pairs) {
        println!("{}", yellow_out(&line));
    }
}

// ------------------------------------------------------------------------- rekey

// what "gitz rekey" found about the pairs
pub struct Rekey {
    // (the encrypted file, its content for the new key)
    pub prepared: Vec<(String, String)>,
    pub skipped: Vec<String>,
}

/**
 * gitz rekey: the password of GITZ_ENV comes from the key, so another key is another password
 * and every encrypted file of a pair has to be written again: opened with the old key,
 * encrypted with the new one. Nothing is written here, only prepared (all or nothing).
 */
pub fn rekey_prepare(repo: &Repo, old: &KeyRef, new: &KeyRef) -> Result<Rekey, String> {
    let env = config::load_env(&repo.root)?;
    let mut out = Rekey { prepared: Vec::new(), skipped: Vec::new() };
    let mut passwords: Option<(String, String)> = None;
    for pair in &env.pairs {
        let Some(content) = read(&repo.root, &pair.encrypted)? else {
            out.skipped.push(format!("{} (GITZ_ENV: the file doesn't exist)", pair.encrypted));
            continue;
        };
        if passwords.is_none() {
            passwords = Some((crypto::env_password(old)?, crypto::env_password(new)?));
        }
        let (old_password, new_password) = passwords.as_ref().expect("set above");
        let plain = match envcrypt::process(Mode::Decrypt, &content, &env.mask, old_password) {
            Ok(plain) => plain,
            // gitz rekey run a second time
            Err(_) if envcrypt::process(Mode::Decrypt, &content, &env.mask, new_password).is_ok() => {
                out.skipped.push(format!("{} (GITZ_ENV: already for the new key)", pair.encrypted));
                continue;
            }
            Err(e) => return Err(format!(">{}<: can't be opened with the old key: {e}", pair.encrypted)),
        };
        let rekeyed = envcrypt::process(Mode::Encrypt, &plain, &env.mask, new_password).map_err(|e| format!(">{}<: {e}", pair.encrypted))?;
        if rekeyed == content {
            out.skipped.push(format!("{} (GITZ_ENV: no encrypted value in it)", pair.encrypted));
            continue;
        }
        out.prepared.push((pair.encrypted.clone(), rekeyed));
    }
    Ok(out)
}

// The prepared files written, and staged when git tracks them. Returns the lines to print.
pub fn rekey_write(repo: &Repo, rekey: &Rekey) -> Result<Vec<String>, String> {
    let index = repo.index()?;
    let mut lines = Vec::new();
    for (path, content) in &rekey.prepared {
        write(&repo.root.join(path), content, false)?;
        if index.contains_key(path) {
            repo.git(&["--literal-pathspecs", "add", "--", path])?;
            lines.push(format!("rekeyed, staged: {path} (GITZ_ENV)"));
        } else {
            lines.push(format!("rekeyed: {path} (GITZ_ENV; git doesn't track it: nothing staged)"));
        }
    }
    Ok(lines)
}
