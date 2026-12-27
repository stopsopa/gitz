/**
 * gitz: selected files of a git repository stay plain in the working directory and are stored
 * encrypted in git (in .git and on the remote). The key comes from the ssh-agent.
 *
 * This file: the arguments of the command line, --help, --version. See:
 *   config.rs     gitz.sh, the list of encrypted files; GITZ_ENV, GITZ_MASK
 *   crypto.rs     the key (GITZ_SSH_KEY) and the encryption library
 *   repo.rs       what gitz asks git for and writes into .git
 *   filter.rs     called by git: clean, smudge, textconv, merge
 *   guard.rs      called by git (hooks) and by a person / CI: verify
 *   commands.rs   called by a person: init, add, remove, status, rekey
 *   envcmd.rs     called by a person: encrypt, decrypt (the pairs of GITZ_ENV)
 *   envcrypt.rs   an env file with encrypted values (the format of securenv)
 *   agent.rs      a signature of the ssh-agent, for the password of GITZ_ENV
 *   envfile.rs    .git/.env or .env of a repository: values which win over the shell
 *   events.rs     GITZ_EVENT_ADD: a command of the user run after gitz add
 *   login.rs      gitz status: will the key be in the ssh-agent after a restart
 *   update.rs     gitz --update
 */
mod agent;
mod commands;
mod config;
mod crypto;
mod envcmd;
mod envcrypt;
mod envfile;
mod events;
mod filter;
mod guard;
mod login;
mod repo;
mod update;
mod util;

use crate::util::{env, red};

pub const NAME: &str = "gitz";
pub const VERSION: &str = env!("GITZ_BUILD_VERSION");

struct Var {
    name: &'static str,
    default: &'static str,
    about: &'static str,
}

const VARS: [Var; 7] = [
    Var {
        name: crypto::ENV_KEY,
        default: "",
        about: "REQUIRED. Which key of the ssh-agent encrypts: the path of its private key file, of its public key file (*.pub), or its fingerprint (SHA256:...). It only names the key: the key has to be loaded in the ssh-agent (ssh-add). ssh-ed25519 or ssh-rsa",
    },
    Var {
        name: "SSH_AUTH_SOCK",
        default: "",
        about: "the ssh-agent which has that key loaded (set by the agent itself)",
    },
    Var {
        name: events::ENV_ADD,
        default: "",
        about: "a command of yours which gitz add runs at its end. Not defined: nothing is run. Everything about it, with an example script: https://github.com/stopsopa/gitz#gitz_event_add",
    },
    Var {
        name: login::ENV_CHECK,
        default: "true",
        about: "false: gitz status doesn't check whether the key comes back after a restart (macOS: the check loads the keys of the Keychain into a throwaway ssh-agent)",
    },
    Var {
        name: config::ENV_TEMPLATE,
        default: config::TEMPLATE_URL,
        about: "gitz init: where the template of gitz.sh comes from, an url or a local file",
    },
    Var {
        name: update::ENV_RELEASES,
        default: update::RELEASES,
        about: "gitz --update: where the releases are, an url or a local directory",
    },
    Var {
        name: update::ENV_CONFIRM,
        default: "true",
        about: "false: gitz --update doesn't ask before replacing the binary",
    },
];

// text broken into lines of at most `width` characters, at spaces
fn wrap(text: &str, width: usize) -> Vec<String> {
    let mut lines = Vec::new();
    let mut line = String::new();
    for word in text.split_whitespace() {
        if !line.is_empty() && line.chars().count() + 1 + word.chars().count() > width {
            lines.push(std::mem::take(&mut line));
        }
        if !line.is_empty() {
            line.push(' ');
        }
        line.push_str(word);
    }
    if !line.is_empty() {
        lines.push(line);
    }
    lines
}

/**
 * Every env var gitz reads, one block for each (no table: a table is as wide as its longest
 * value, and in a terminal it wraps into something nobody can read):
 *
 *   GITZ_CONFIRM:
 *     false: gitz --update doesn't ask before replacing the binary
 *       default       : >true<
 *       shell         : >false<
 *       used by gitz  : >false<
 *
 * default: what gitz uses when nothing is defined. shell: what is defined in the shell gitz
 * was started from. used by gitz: what this run really works with.
 * When an env file was found, one more line between shell and used by gitz, named after the
 * file: ".git/.env     : >...<" or ".env          : >...<".
 * Values are between > and <: an empty one (><) and spaces at its ends are visible.
 */
fn vars_list() -> String {
    let mut out = Vec::new();
    for var in &VARS {
        // after envfile::load the environment already has the values of the env file on top
        let used = env(var.name).unwrap_or_else(|| var.default.to_string());
        out.push(format!("{}:", var.name));
        for line in wrap(var.about, 84) {
            out.push(format!("  {line}"));
        }
        out.push(format!("    default       : >{}<", var.default));
        out.push(format!("    shell         : >{}<", envfile::shell_value(var.name).unwrap_or_default()));
        // An env file was found (.git/.env or .env): every variable gets a line with the name
        // of that file and what the file defines for it (><: the file doesn't define it, or
        // defines it empty)
        if let Some(label) = envfile::loaded().label {
            out.push(format!("    {label:<13} : >{}<", envfile::file_value(var.name).unwrap_or_default()));
        }
        out.push(format!("    used by gitz  : >{used}<"));
        out.push(String::new());
    }
    out.pop();
    out.join("\n")
}

fn help() -> String {
    format!(
        r#"
{NAME} {VERSION}

Selected files of a git repository stay plain in the working directory and are stored
encrypted in git (in .git and on the remote). The key comes from the ssh-agent.

The files are listed in gitz.sh, in the root of the repository (committed):

    GITZ_LIST=(
        ".env"
        "secrets/token.txt"
    )

    one file in each line, the path relative to the root, only files (never a directory).
    gitz reads this file, it never executes it.

In a git repository:

  gitz init             once in every clone: creates gitz.sh when there is none (from the
                        template), defines the filter of gitz in .git/config, writes
                        "* filter=gitz" to .git/info/attributes, installs the hooks.
                        In a clone which came with gitz.sh: decrypts the listed files.
                        Nothing outside of this repository is changed.
  gitz add <file or directory>...
                        puts the files on the list. Only gitz.sh is changed, NOTHING IS STAGED:
                        "git add gitz.sh <files>" is yours to do (git encrypts a listed file
                        when it is staged).
                        A directory: every file below it, each as its own line (files ignored
                        by git are skipped). Does "gitz init" first when it was not done.
                        {event} defined: that command of yours is run at the end,
                        see https://github.com/stopsopa/gitz#gitz_event_add
  gitz remove <file>... takes the files off the list. Only gitz.sh is changed, nothing is
                        staged; staged afterwards a file is stored plain from that commit on
  gitz status           is everything set up (gitz.sh, the key, the ssh-agent, filters, hooks),
                        then every listed file: plain or encrypted in the working directory,
                        staged, in the last commit and on the remote, and for which key.
                        Exit code 1 when something is wrong
  gitz verify [<commit or range>...]
                        exit code 1 when a listed file is stored plain in the commits
                        (default: the last one). Needs no key: for CI
  gitz rekey <new key> [--rewrap-only]
                        every listed file encrypted again for the new key (staged; then
                        change {key}, commit, push).
                        --rewrap-only: only the key lines of the files change

  gitz encrypt [<file>...]
  gitz decrypt [<file>...]
                        env files with encrypted VALUES, see "GITZ_ENV" below

  gitz --help
  gitz --version
  gitz --update [<tag> | --check]
                        replace this binary with the latest (or the given) release

After that everything is plain git:

  git add / git commit  the listed files are encrypted on the way into git
  git pull / checkout   and decrypted on the way out
  git diff              shows plain text
  git push              stopped when a listed file is stored plain in what is pushed

Called by git, not by you: gitz filter-process, clean, smudge, textconv, merge, hook.

Without the key ({key} not defined, or not in the ssh-agent) git add, commit, checkout
and pull stop at a listed file; files which are not listed don't need it. git push needs it in a
repository which lists files. A broken gitz.sh stops all of them.

Environment variables (default: what gitz uses when nothing is defined, shell: what is
defined in this shell, used by gitz: what this run works with; values are between > and <):

{table}

Env file of a repository: .git/.env, or when there is none .env (not when git tracks it),
in the root of the repository. A variable of gitz defined there wins over the shell, also
an empty one (switched off in that repository). When such a file is found, every variable
above has a line named after it (.git/.env or .env) between "shell" and "used by gitz".
{envfile}
  gitz --env            the variables of gitz which are defined, after the env file was
                        applied, as NAME=value lines
  gitz --env export     the same as "export NAME=value": eval "$(gitz --env export)"

GITZ_ENV: env files which are committed with only their values encrypted (names of the
variables, comments and layout stay readable). Pairs in gitz.sh, next to GITZ_LIST:

    GITZ_ENV=(
        ".env::.env.enc"
    )
    GITZ_MASK="ENCODEMASK"

    "plain file::encrypted file", paths relative to the root. The plain file stays on this
    machine (put it into .gitignore), the encrypted one is committed like any other file.
    GITZ_MASK is optional: the name of the variable of the env file which holds the mask,
    a regular expression: a variable whose name matches it gets its value encrypted
    (default: ENCODEMASK, e.g. a line ENCODEMASK="/^SECRET_/" in .env). Lines which start
    with ## are encrypted too.

    It is automatic, by the hooks of gitz:

  git commit            a plain file which changed is encrypted, and its encrypted file goes
                        into that commit. Without the key the commit is stopped.
                        When nothing else is in the commit git says "nothing to commit" (it
                        decides before the hook): the file is staged, commit once more
  git pull / checkout   an encrypted file which changed is decrypted into its plain file.
                        A plain file with changes of yours which are in no commit is never
                        overwritten: a warning says how to keep yours or take the new one
  gitz init             in a new clone: creates the plain files

    and by hand at any time:

  gitz encrypt          every pair: plain file -> encrypted file (.env -> .env.enc)
  gitz decrypt          every pair: encrypted file -> plain file, which is overwritten
                        (.env.enc -> .env)
  gitz encrypt <file>...
  gitz decrypt <file>...
                        only the pairs of these files (either file of a pair names it)

    The password comes from the key of
    {key} in the ssh-agent (the same key in another clone: the same password), and
    the same file always gives the same encrypted file. gitz rekey writes the encrypted
    files again for the new key. The format is the one of https://github.com/stopsopa/securenv

Encryption: format ssenc1 of https://github.com/stopsopa/encrypt (AES-256-CTR + HMAC-SHA-256,
text line by line: an edit changes only the edited lines of the stored file).

https://github.com/stopsopa/gitz
"#,
        key = crypto::ENV_KEY,
        event = events::ENV_ADD,
        table = vars_list(),
        envfile = format!("Here: {}\n", envfile::describe())
    )
}

fn dispatch(args: &[String]) -> Result<i32, String> {
    let Some((command, rest)) = args.split_first() else {
        print!("{}", help());
        return Ok(1);
    };
    // Every command a person calls says first which env file changed its variables (nothing
    // when there is none). Not the commands git calls (their stdout is data or belongs to
    // git), not --env (its stdout is for eval), not --version (one exact line, also read by
    // --update), not --help (it says it in its text).
    if matches!(command.as_str(), "init" | "add" | "remove" | "status" | "rekey" | "verify" | "encrypt" | "decrypt" | "--update") {
        if let Some(summary) = envfile::summary() {
            println!("{summary}");
        } else if let Some(refused) = &envfile::loaded().refused {
            println!("{refused}");
        }
    }
    match command.as_str() {
        "--help" | "-h" | "help" => {
            print!("{}", help());
            Ok(0)
        }
        "--version" | "-v" => {
            println!("{NAME} {VERSION}");
            Ok(0)
        }
        "--env" => env_command(rest),
        "--update" => update::run_update(rest),
        "init" => commands::init(rest),
        "add" => commands::add(rest),
        "remove" => commands::remove(rest),
        "status" => commands::status(rest),
        "rekey" => commands::rekey(rest),
        "verify" => guard::verify(rest),
        "encrypt" => envcmd::encrypt(rest),
        "decrypt" => envcmd::decrypt(rest),
        "filter-process" => filter::process(),
        "clean" | "smudge" => filter::one(command, rest),
        "textconv" => filter::textconv(rest),
        "merge" => filter::merge(rest),
        "hook" => guard::hook(rest),
        other => Err(format!("unknown command >{other}<, see: gitz --help")),
    }
}

// a value as a shell reads it back unchanged
fn shell_quote(value: &str) -> String {
    let plain = !value.is_empty() && value.chars().all(|c| c.is_ascii_alphanumeric() || "_./:@%+=,-".contains(c));
    if plain {
        value.to_string()
    } else {
        format!("'{}'", value.replace('\'', "'\\''"))
    }
}

/**
 * gitz --env [export]: the variables of gitz which are defined, with the values gitz uses
 * (the shell, and on top of it the env file of the repository). stdout has only the lines
 * NAME=value (or "export NAME=value"): ready for eval. Where the values came from is said on
 * stderr.
 */
fn env_command(args: &[String]) -> Result<i32, String> {
    let export = match args {
        [] => false,
        [word] if word == "export" => true,
        _ => return Err("--env takes nothing or 'export': gitz --env, gitz --env export".to_string()),
    };
    // stdout stays pure (it is for eval): where the values came from goes to stderr
    eprintln!("# {}", envfile::describe());
    for var in &VARS {
        if !var.name.starts_with("GITZ_") {
            continue;
        }
        if let Some(value) = env(var.name) {
            println!("{}{}={}", if export { "export " } else { "" }, var.name, shell_quote(&value));
        }
    }
    // GITZ_* variables of the env file which gitz itself doesn't read: they are for the
    // commands gitz starts (the one of GITZ_EVENT_ADD)
    let mut seen: Vec<&str> = VARS.iter().map(|var| var.name).collect();
    for (name, _) in &envfile::loaded().values {
        if seen.contains(&name.as_str()) {
            continue;
        }
        seen.push(name);
        if let Some(value) = env(name) {
            println!("{}{name}={}", if export { "export " } else { "" }, shell_quote(&value));
        }
    }
    Ok(0)
}

/**
 * "gitz status | head -n 1": head closes the pipe after one line, and the next println! of
 * gitz would end the program with a panic and its long message. A reader which went away is
 * not an error of gitz: it ends quietly, with the exit code a shell reports for a program
 * stopped by a closed pipe (141 = 128 + SIGPIPE).
 */
fn quiet_on_closed_pipe() {
    let default = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        let message = info
            .payload()
            .downcast_ref::<String>()
            .map(String::as_str)
            .or_else(|| info.payload().downcast_ref::<&str>().copied())
            .unwrap_or("");
        if message.starts_with("failed printing to std") && message.contains("Broken pipe") {
            std::process::exit(141);
        }
        default(info);
    }));
}

fn main() {
    quiet_on_closed_pipe();

    // the env file of the repository first: everything below already sees its values
    let names: Vec<&str> = VARS.iter().map(|var| var.name).collect();
    envfile::load(&names);

    let args: Vec<String> = std::env::args().skip(1).collect();
    let code = match dispatch(&args) {
        Ok(code) => code,
        Err(e) => {
            eprintln!("{}", red(&format!("gitz error: {e}")));
            1
        }
    };
    std::process::exit(code);
}
