/**
 * gitz: selected files of a git repository stay plain in the working directory and are stored
 * encrypted in git (in .git and on the remote). The key comes from the ssh-agent.
 *
 * This file: the arguments of the command line, --help, --version. See:
 *   config.rs     gitz.sh, the list of encrypted files
 *   crypto.rs     the key (GITZ_SSH_KEY) and the encryption library
 *   repo.rs       what gitz asks git for and writes into .git
 *   filter.rs     called by git: clean, smudge, textconv, merge
 *   guard.rs      called by git (hooks) and by a person / CI: verify
 *   commands.rs   called by a person: init, add, remove, status, rekey
 *   login.rs      gitz status: will the key be in the ssh-agent after a restart
 *   update.rs     gitz --update
 */
mod commands;
mod config;
mod crypto;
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

const VARS: [Var; 6] = [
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

// every env var gitz reads: its default, what is defined in this shell, what gitz will use
fn vars_table() -> String {
    let rows: Vec<[String; 4]> = VARS
        .iter()
        .map(|var| {
            let defined = env(var.name);
            let used = defined.clone().unwrap_or_else(|| var.default.to_string());
            [
                var.name.to_string(),
                var.default.to_string(),
                defined.unwrap_or_default(),
                used,
            ]
        })
        .collect();
    let header = ["variable", "default", "defined in this shell", "used by gitz"];
    let width = |i: usize| {
        rows.iter()
            .map(|r| r[i].chars().count())
            .chain([header[i].chars().count()])
            .max()
            .unwrap_or(0)
    };
    let widths = [width(0), width(1), width(2), width(3)];
    let row = |cells: [&str; 4]| {
        let mut line = String::from(" ");
        for (i, cell) in cells.iter().enumerate() {
            line.push_str(&format!(" {cell:<w$} ", w = widths[i]));
            if i < 3 {
                line.push('|');
            }
        }
        line.trim_end().to_string()
    };
    let mut out = vec![row(header)];
    out.push(format!(
        " {}",
        widths.iter().map(|w| "-".repeat(w + 2)).collect::<Vec<_>>().join("|")
    ));
    for r in &rows {
        out.push(row([&r[0], &r[1], &r[2], &r[3]]));
    }
    out.push(String::new());
    for var in &VARS {
        out.push(format!("  {:<w$}  {}", var.name, var.about, w = widths[0]));
    }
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
                        puts the files on the list and stages them encrypted (and gitz.sh).
                        A directory: every file below it, each as its own line (files ignored
                        by git are skipped). Does "gitz init" first when it was not done.
  gitz remove <file>... takes the files off the list and stages them plain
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

A misconfigured gitz ({key} not defined, the key not in the ssh-agent, a broken
gitz.sh) stops git add, commit, checkout, pull and push in a repository which lists files.

Environment variables:

{table}

Encryption: format ssenc1 of https://github.com/stopsopa/encrypt (AES-256-CTR + HMAC-SHA-256,
text line by line: an edit changes only the edited lines of the stored file).

https://github.com/stopsopa/gitz
"#,
        key = crypto::ENV_KEY,
        table = vars_table()
    )
}

fn dispatch(args: &[String]) -> Result<i32, String> {
    let Some((command, rest)) = args.split_first() else {
        print!("{}", help());
        return Ok(1);
    };
    match command.as_str() {
        "--help" | "-h" | "help" => {
            print!("{}", help());
            Ok(0)
        }
        "--version" | "-v" => {
            println!("{NAME} {VERSION}");
            Ok(0)
        }
        "--update" => update::run_update(rest),
        "init" => commands::init(rest),
        "add" => commands::add(rest),
        "remove" => commands::remove(rest),
        "status" => commands::status(rest),
        "rekey" => commands::rekey(rest),
        "verify" => guard::verify(rest),
        "filter-process" => filter::process(),
        "clean" | "smudge" => filter::one(command, rest),
        "textconv" => filter::textconv(rest),
        "merge" => filter::merge(rest),
        "hook" => guard::hook(rest),
        other => Err(format!("unknown command >{other}<, see: gitz --help")),
    }
}

fn main() {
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
