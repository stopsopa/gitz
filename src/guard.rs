/**
 * The guards which look at what is really stored in git: "gitz verify" and the four hooks.
 *
 *   gitz verify [<commit or range>...]     exit 1 when a listed file is stored plain
 *   gitz hook pre-commit                   the same for what is about to be committed (the index)
 *   gitz hook pre-push <remote> <url>      the same for every commit which is about to be pushed
 *   gitz hook post-checkout|post-merge     only reports, never stops anything
 *
 * "Listed" always means: on the list of the gitz.sh of THAT commit (or of the index), not of
 * the working directory. Whether a file is encrypted is read from its content, no key is
 * needed: "gitz verify" works in CI.
 *
 * The files of GITZ_ENV are checked the same way and at the same places: every variable
 * matched by the mask has to be stored with an encrypted value ("securenv:..."), also read
 * from the content without a key.
 */
use std::collections::{HashMap, HashSet};
use std::io::Read;

use crate::config::{self, CONFIG};
use crate::crypto;
use crate::repo::{CatFile, Repo};
use crate::util::{green, join, red, yellow};

const ZERO: &str = "0000000000000000000000000000000000000000";

// what one snapshot (a commit, or the index) says about the listed files
#[derive(Default)]
pub struct Report {
    // gitz.sh of the snapshot can't be read: nothing else is known
    pub broken: Option<String>,
    // path -> keys which open it
    pub encrypted: Vec<(String, Vec<String>)>,
    pub plain: Vec<String>,
    // listed, but not in the snapshot
    pub missing: Vec<String>,
    pub listed: Vec<String>,
    // the files of GITZ_ENV which are in the snapshot
    pub env: Vec<String>,
    // (path, what is wrong with its stored version): values stored plain, or it can't be read
    pub env_plain: Vec<(String, String)>,
}

pub struct Checker<'a> {
    pub repo: &'a Repo,
    cat: CatFile,
    // id of a blob -> keys which open it, None: it is plain
    known: HashMap<String, Option<Vec<String>>>,
}

impl<'a> Checker<'a> {
    pub fn new(repo: &'a Repo) -> Result<Checker<'a>, String> {
        Ok(Checker {
            repo,
            cat: CatFile::start(&repo.root)?,
            known: HashMap::new(),
        })
    }

    pub fn blob(&mut self, object: &str) -> Result<Option<Vec<u8>>, String> {
        self.cat.blob(object)
    }

    fn keys_of(&mut self, id: &str) -> Result<Option<Vec<String>>, String> {
        if let Some(known) = self.known.get(id) {
            return Ok(known.clone());
        }
        let keys = self.cat.blob(id)?.and_then(|content| crypto::slots(&content));
        self.known.insert(id.to_string(), keys.clone());
        Ok(keys)
    }

    // files: path -> id of the blob, of everything in the snapshot
    fn report(&mut self, files: &HashMap<String, String>) -> Result<Report, String> {
        let mut report = Report::default();
        let Some(id) = files.get(CONFIG) else {
            return Ok(report);
        };
        let text = self.cat.blob(id)?.unwrap_or_default();
        report.listed = match config::parse(&String::from_utf8_lossy(&text)) {
            Ok(list) => list,
            Err(e) => {
                report.broken = Some(format!("{CONFIG}: {e}"));
                return Ok(report);
            }
        };
        for path in report.listed.clone() {
            match files.get(&path) {
                None => report.missing.push(path),
                Some(id) => match self.keys_of(id)? {
                    Some(keys) => report.encrypted.push((path, keys)),
                    None => report.plain.push(path),
                },
            }
        }
        // GITZ_ENV of the same gitz.sh: every value matched by the mask has to be encrypted
        let env = match config::parse_env(&String::from_utf8_lossy(&text)) {
            Ok(env) => env,
            Err(e) => {
                report.broken = Some(format!("{CONFIG}: {e}"));
                return Ok(report);
            }
        };
        for path in env.files {
            let Some(id) = files.get(&path) else { continue };
            let content = self.cat.blob(id)?.unwrap_or_default();
            let wrong = match std::str::from_utf8(&content) {
                Ok(text) => match crate::envcrypt::plain_names(text, &env.mask) {
                    Ok(names) if names.is_empty() => None,
                    Ok(names) => Some(format!("these values are stored PLAIN: {}", join(&names))),
                    Err(e) => Some(format!("it can't be checked: {e}")),
                },
                Err(_) => Some("it is not a text file".to_string()),
            };
            if let Some(wrong) = wrong {
                report.env_plain.push((path.clone(), wrong));
            }
            report.env.push(path);
        }
        Ok(report)
    }

    pub fn index(&mut self) -> Result<Report, String> {
        let files = self.repo.index()?;
        self.report(&files)
    }

    // None: no such commit
    pub fn commit(&mut self, commit: &str) -> Result<Option<Report>, String> {
        match self.repo.tree(commit)? {
            Some(files) => self.report(&files).map(Some),
            None => Ok(None),
        }
    }
}

fn short(repo: &Repo, commit: &str) -> String {
    repo.git(&["log", "-1", "--format=%h %s", commit])
        .unwrap_or_else(|_| commit.to_string())
}

// what is wrong in a snapshot, as lines for a person. Empty: nothing
fn complaints(what: &str, report: &Report) -> Vec<String> {
    let mut lines = Vec::new();
    if let Some(e) = &report.broken {
        lines.push(format!("{what}: {e}"));
    }
    for path in &report.plain {
        lines.push(format!("{what}: >{path}< is on the list of {CONFIG} but it is stored PLAIN"));
    }
    for (path, wrong) in &report.env_plain {
        lines.push(format!("{what}: >{path}< is in GITZ_ENV of {CONFIG} but {wrong}"));
    }
    lines
}

const HOW_TO_FIX: &str = "  how to fix it (the working directory keeps the plain file, only what is staged changes):
      git add --renormalize -- \"<path>\"        (in a repository with \"gitz init\" done: the filter encrypts it)
      git commit                               (a commit which is not pushed yet: git commit --amend)
  a plain version which was already pushed stays in the history: change the secret in that file";

/**
 * gitz verify [<commit or range>...]
 * No arguments: the last commit (HEAD). "a..b": every commit of the range.
 */
pub fn verify(args: &[String]) -> Result<i32, String> {
    let repo = Repo::find()?;
    let mut commits = Vec::new();
    if args.is_empty() {
        commits.push(repo.git(&["rev-parse", "--verify", "HEAD^{commit}"]).map_err(|_| "there is no commit yet".to_string())?);
    }
    for arg in args {
        if arg.starts_with('-') {
            return Err(format!("usage: gitz verify [<commit or range>...]   (got >{arg}<)"));
        }
        if arg.contains("..") {
            let list = repo.git(&["rev-list", arg]).map_err(|e| format!(">{arg}< is not a range of commits: {e}"))?;
            commits.extend(list.lines().map(str::to_string));
        } else {
            let spec = format!("{arg}^{{commit}}");
            commits.push(repo.git(&["rev-parse", "--verify", &spec]).map_err(|_| format!(">{arg}< is not a commit"))?);
        }
    }

    let mut checker = Checker::new(&repo)?;
    let mut bad = Vec::new();
    let mut encrypted = 0;
    for commit in &commits {
        let Some(report) = checker.commit(commit)? else { continue };
        encrypted += report.encrypted.len();
        bad.extend(complaints(&format!("commit {}", short(&repo, commit)), &report));
    }
    if bad.is_empty() {
        println!(
            "gitz verify: ok, {} commit(s) checked, no listed file is stored plain ({encrypted} encrypted file version(s))",
            commits.len()
        );
        return Ok(0);
    }
    for line in &bad {
        eprintln!("{}", red(&format!("gitz verify: {line}")));
    }
    eprintln!("{HOW_TO_FIX}");
    Ok(1)
}

// the key works, or the reason why not
fn key_problem() -> Option<String> {
    crypto::env_key().and_then(|key| crypto::check_agent(&key)).err()
}

fn pre_commit(repo: &Repo) -> Result<i32, String> {
    let mut checker = Checker::new(repo)?;
    let report = checker.index()?;
    if report.broken.is_none() && report.listed.is_empty() && report.env.is_empty() {
        return Ok(0);
    }

    let mut bad = complaints("this commit", &report);
    for path in &report.missing {
        bad.push(format!(
            "this commit: >{path}< is on the list of {CONFIG} but it is not in the commit (deleted? renamed? never added?)\n      the file was moved:     gitz add \"<new path>\" && gitz remove \"{path}\"\n      the file is gone:       gitz remove \"{path}\"\n      it was never added:     git add \"{path}\""
        ));
    }
    let staged: HashSet<String> = repo
        .names(&["diff", "--cached", "--name-only", "-z"])
        .unwrap_or_default()
        .into_iter()
        .collect();
    // the key matters only for a commit which changes a listed file
    if report.listed.iter().any(|path| staged.contains(path)) {
        if let Some(e) = key_problem() {
            bad.push(format!("the key of gitz doesn't work: {e}"));
        }
    }
    // the hook is still here, but what makes git call the filter is gone: git add stores plain
    if !repo.has_filter_for_all() || !repo.missing_settings().is_empty() {
        bad.push(
            "the filter of gitz is not set up in this clone any more (.git/info/attributes or .git/config was changed): files are staged without encryption\n      set it up again:        gitz init\n      then stage again:       git add --renormalize -- \"<path>\"".to_string(),
        );
    }
    if !bad.is_empty() {
        for line in &bad {
            eprintln!("{}", red(&format!("gitz pre-commit: {line}")));
        }
        if !report.plain.is_empty() || !report.env_plain.is_empty() {
            eprintln!("{HOW_TO_FIX}");
        }
        eprintln!("{}", red("gitz pre-commit: the commit is stopped"));
        return Ok(1);
    }

    // Readable diffs for the lists as they are now: gitz.sh is often edited by hand, and until
    // the attributes follow it "git diff" of a new file of a list shows it as it is stored.
    // Only here, after the checks: a clone whose attributes are gone has to be stopped above,
    // not quietly repaired
    if let Ok(Some(list)) = config::load(&repo.root) {
        let _ = repo.write_attributes(&list);
    }

    let going: Vec<String> = report
        .encrypted
        .iter()
        .map(|(path, _)| path.clone())
        .filter(|path| staged.contains(path))
        .collect();
    if !going.is_empty() {
        eprintln!("{}", green(&format!("gitz: committed encrypted: {}", join(&going))));
    }
    let values: Vec<String> = report.env.iter().filter(|path| staged.contains(*path)).cloned().collect();
    if !values.is_empty() {
        eprintln!("{}", green(&format!("gitz: committed with encrypted values: {}", join(&values))));
    }

    // staged symbolic links: "<mode> <id> <stage>\t<path>", the mode of a link is 120000
    let links: HashSet<String> = repo
        .names(&["ls-files", "-s", "-z"])
        .unwrap_or_default()
        .into_iter()
        .filter_map(|entry| entry.split_once('\t').map(|(meta, path)| (meta.to_string(), path.to_string())))
        .filter(|(meta, _)| meta.starts_with("120000 "))
        .map(|(_, path)| path)
        .collect();

    // a new file next to listed ones: gitz can't know whether it is a secret too
    let listed: HashSet<&String> = report.listed.iter().collect();
    let directories: HashSet<&str> = report
        .listed
        .iter()
        .filter_map(|path| path.rsplit_once('/').map(|(dir, _)| dir))
        .collect();
    let new: Vec<String> = repo
        .names(&["diff", "--cached", "--name-only", "--diff-filter=A", "-z"])
        .unwrap_or_default()
        .into_iter()
        .filter(|path| !listed.contains(path))
        .filter(|path| path.rsplit_once('/').is_some_and(|(dir, _)| directories.contains(dir)))
        // a symbolic link can't be encrypted (git stores only the path it points to): no warning
        .filter(|path| !links.contains(path))
        .collect();
    if !new.is_empty() {
        eprintln!(
            "{}",
            yellow(&format!(
                "gitz warning: new file(s) next to encrypted ones are committed PLAIN: {}\n  if they should be encrypted, before the push: gitz add <path> && git commit --amend",
                join(&new)
            ))
        );
    }
    Ok(0)
}

// commits which the push sends: "<local ref> <local id> <remote ref> <remote id>" in each line of stdin
fn pushed_commits(repo: &Repo, remote: &str, stdin: &str) -> Result<Vec<String>, String> {
    let mut commits = Vec::new();
    let mut seen = HashSet::new();
    for line in stdin.lines() {
        let parts: Vec<&str> = line.split_whitespace().collect();
        let [_local_ref, local, _remote_ref, remote_id] = parts[..] else { continue };
        // a ref deleted on the remote: nothing is sent
        if local == ZERO {
            continue;
        }
        let not_remotes = format!("--remotes={remote}");
        let range = format!("{remote_id}..{local}");
        // a new branch, or the remote has something which is not here: everything no remote branch has yet
        let known = remote_id != ZERO && repo.ok(&["cat-file", "-e", &format!("{remote_id}^{{commit}}")]);
        let list = if known {
            repo.git(&["rev-list", &range])?
        } else {
            repo.git(&["rev-list", local, "--not", &not_remotes])?
        };
        for commit in list.lines() {
            if seen.insert(commit.to_string()) {
                commits.push(commit.to_string());
            }
        }
        // the pushed commit itself always: it is what the branch of the remote will show
        if seen.insert(local.to_string()) {
            commits.insert(0, local.to_string());
        }
    }
    Ok(commits)
}

fn pre_push(repo: &Repo, args: &[String], stdin: &str) -> Result<i32, String> {
    let remote = args.first().map(String::as_str).unwrap_or("origin");
    let commits = pushed_commits(repo, remote, stdin)?;
    let mut checker = Checker::new(repo)?;
    let mut bad = Vec::new();
    let mut going: Vec<String> = Vec::new();
    let mut anything_listed = false;
    for commit in &commits {
        let Some(report) = checker.commit(commit)? else { continue };
        anything_listed = anything_listed || !report.listed.is_empty();
        bad.extend(complaints(&format!("commit {}", short(repo, commit)), &report));
        for (path, _) in report.encrypted {
            if !going.contains(&path) {
                going.push(path);
            }
        }
    }
    if anything_listed {
        if let Some(e) = key_problem() {
            bad.push(format!("the key of gitz doesn't work: {e}"));
        }
    }
    if !bad.is_empty() {
        for line in &bad {
            eprintln!("{}", red(&format!("gitz pre-push: {line}")));
        }
        eprintln!("{HOW_TO_FIX}");
        eprintln!("{}", red("gitz pre-push: the push is stopped, nothing was sent"));
        return Ok(1);
    }
    if !going.is_empty() {
        going.sort();
        eprintln!("{}", green(&format!("gitz: pushed encrypted: {}", join(&going))));
    }
    Ok(0)
}

// after a checkout or a pull: nothing can be stopped any more, only said
fn after(repo: &Repo, from: Option<String>) -> Result<i32, String> {
    let list = match config::load(&repo.root) {
        Ok(list) => list.unwrap_or_default(),
        Err(e) => {
            eprintln!("{}", red(&format!("gitz: {e}")));
            return Ok(0);
        }
    };
    // readable diffs and merges for the list as it is now
    if let Err(e) = repo.write_attributes(&list) {
        eprintln!("{}", yellow(&format!("gitz warning: {e}")));
    }
    let env_files = config::load_env(&repo.root).map(|env| env.files).unwrap_or_default();
    if list.is_empty() && env_files.is_empty() {
        return Ok(0);
    }

    let mut checker = Checker::new(repo)?;
    if let Some(report) = checker.commit("HEAD")? {
        for line in complaints("the commit which is checked out", &report) {
            eprintln!("{}", red(&format!("gitz: {line}")));
        }
        if !report.plain.is_empty() || !report.env_plain.is_empty() {
            eprintln!(
                "{}",
                red("gitz: A LISTED FILE CAME PLAIN: somebody committed it without gitz (a clone without \"gitz init\"?). Treat what is in it as leaked.")
            );
            eprintln!("{HOW_TO_FIX}");
        }
    }

    if let Some(from) = from.filter(|from| from != ZERO) {
        let listed: HashSet<&String> = list.iter().chain(&env_files).collect();
        let changed: Vec<String> = repo
            .names(&["diff", "--name-only", "-z", &from, "HEAD"])
            .unwrap_or_default()
            .into_iter()
            .filter(|path| listed.contains(path) && repo.root.join(path).is_file())
            .collect();
        if !changed.is_empty() {
            eprintln!("{}", green(&format!("gitz: decrypted: {}", join(&changed))));
        }
    }
    Ok(0)
}

// gitz hook <name> [arguments of the hook]
pub fn hook(args: &[String]) -> Result<i32, String> {
    let Some((name, rest)) = args.split_first() else {
        return Err("usage: gitz hook <pre-commit|pre-push|post-checkout|post-merge> ...   (called by git)".to_string());
    };
    let repo = Repo::find()?;
    match name.as_str() {
        "pre-commit" => pre_commit(&repo),
        "pre-push" => {
            let mut stdin = String::new();
            let _ = std::io::stdin().lock().read_to_string(&mut stdin);
            pre_push(&repo, rest, &stdin)
        }
        // <previous HEAD> <new HEAD> <1: a branch was checked out, 0: only files>
        "post-checkout" => after(&repo, rest.first().cloned()),
        "post-merge" => after(&repo, repo.git(&["rev-parse", "--verify", "ORIG_HEAD"]).ok()),
        other => Err(format!("gitz has no hook >{other}<")),
    }
}
