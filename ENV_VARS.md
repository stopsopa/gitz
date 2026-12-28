# Instruction: an env file which overrides the shell, and `--env`

This is an instruction for an AI agent working on a command line program (a Rust binary)
which is configured with environment variables: a fixed set of names with a common prefix
(here `TOOL_*`), each with a default, listed in its `--help`.

**The task has two parts:**

1. the program reads an **env file** (`.git/.env`, else `.env`) at its start, and what that
   file defines **wins over what the shell exports**. So a variable exported once for every
   project (`~/.zshrc`) can be overridden, or switched off, in one project
2. a command **`--env`** prints the variables as the program really uses them, in a form a
   shell can `eval`

Nothing else about the program changes: the same variables, the same defaults, the same
meaning.

## 1. The env file

### Where it is looked for

In this order, **the first file which exists is the one, the other is not looked at**:

1. `<base>/.git/.env`
2. `<base>/.env`

`<base>` is the directory the program was started in. For a program which works on a git
repository it is the root of that repository, also when the program is started in a
subdirectory (find the root by walking up from the current directory until a `.git` is
found; do it without starting a `git` process, the lookup runs at every start. A `.git` which
is a file, `gitdir: <path>`, is a linked worktree or a submodule: the env file is then
`<that path>/.env`. Like git, stop at the directories of `GIT_CEILING_DIRECTORIES`). Outside
of a repository: only `<current directory>/.env`.

Why `.git/.env` first: `.git` is never cloned and never pushed, so that file is private to
one clone by construction. `.env` in the root is the fallback for people who keep one there.

**No file found: the program carries on with what the shell defines.** It is not an error
and nothing is printed about it.

### What is taken from it

- **only the variables the program itself reads** (its own list, the one `--help` shows).
  Every other line is ignored without a word: the `.env` of a project is normally full of
  things which are not for this program
- when the program starts commands of the user (a hook, an event) which have variables of
  their own with the same prefix: take **every variable with the prefix of the program**
  (`TOOL_*`) from the file, not only the ones the program reads. They then reach those
  commands through the environment like everything else, and `--env` lists them after the
  variables of the program
- **what the file defines wins over the shell**, for every one of those variables
- **an empty value wins too**: `TOOL_HOOK=` in the file means "not defined here", also when
  the shell exports a value. That is how one project switches something off
- a variable the file doesn't mention keeps the value of the shell (or its default)

### The format

```sh
# a comment
TOOL_KEY=plain value            # a comment after a value without quotes
export TOOL_HOOK="/bin/bash \"my scripts/hook.sh\""
TOOL_NAME='single $quoted #value'
TOOL_OFF=
not a line at all
```

- one `NAME=value` in each line; `export ` in front is allowed and ignored
- empty lines, lines starting with `#`, and lines which are not `NAME=value` are skipped
- a value in `"double quotes"`: the quotes are removed, `\"` and `\\` inside are a quote and a
  backslash. A value in `'single quotes'`: the quotes are removed, nothing inside is special.
  Without quotes: the value ends at ` #` (a comment), spaces around it are removed
- **nothing is expanded**: `${HOME}` and `$(command)` stay as they are written. The program
  reads the file, no shell does. (Where the program already understands `~/` at the beginning
  of a path, it keeps doing so.)
- when a name is in the file twice, the last one counts

### A `.env` which git tracks is not read

When `<base>/.env` (not `.git/.env`) is tracked by git **and** has a variable of the program
in it, the program does **not** read it, and says so:

```text
/path/project/.env is tracked by git: it is NOT read (a file which comes with a clone must not configure tool). Use .git/.env
```

A tracked file arrives with `git clone` and `git pull`. If the program has a variable which
is a command it runs (a hook, an event), a repository of somebody else could make the program
run anything on the machine of whoever clones it. `.git/.env` can't be delivered that way, so
it has no such rule. Check with `git ls-files --error-unmatch -- .env` in `<base>`, and only
when the file really has a variable of the program (no extra process otherwise).

### When it is read

**The first thing the program does, before any code reads an environment variable**, at
every start: also the starts made by other programs (a git filter, a git hook, a child
process of the program itself). Otherwise a part of the program would work with the value of
the shell and another part with the value of the file.

The simplest implementation: parse the file, and for every variable of the program found in
it remember what the shell had and then put the value of the file into the environment of the
process (`std::env::set_var`, at the top of `main`, before any thread is started). All the
existing code which reads env vars keeps working unchanged, and child processes inherit the
result.

Keep the two things `--help` and `--env` need: the value the shell had before, and the value
the file defined.

### Transparency: say which file was imported

The program must not change its configuration silently.

- **every command a person calls prints, as its first line on stdout, which file was
  imported and which variables came from it:**

  ```text
  /path/project/.git/.env found and imported: TOOL_KEY, TOOL_HOOK
  ```

- no file: no line, the program carries on
- a file which exists but has no variable of the program: no line either (see `--env` for
  where that is still visible)
- a tracked `.env` which was refused: the line of the previous section instead
- **exceptions, where the line must NOT be on stdout**:
  - **`--env`**: its stdout has to be pure, it is made for `eval`. There the same
    information goes to **stderr**
  - `--version`, and any other output which is one exact line read by a program (an update
    which starts the new binary and compares what `--version` prints)
  - commands which are started by other programs and whose stdout is data or belongs to the
    caller (a git filter: stdout is the content of a file)
  - `--help` says it in its text instead (see below)

### In `--help`

- a short paragraph: where the env file is looked for, that it wins over the shell, that an
  empty value switches a variable off, and the line "Here: ..." with what was found in the
  directory the help was called in
- in the list of variables, when an env file was found, **every** variable gets one more
  value line between `shell` and `used by tool`, **named after the file which was found**:
  `.git/.env` or `.env` (the layout of that list is described in `REFORMAT.md`: one block for
  each variable, not a table; the exact format wanted is in the section
  [--help page](#--help-page) at the end of this document):

  ```text
  TOOL_HOOK:
    a command the tool runs after ...
      default       : ><
      shell         : >/bin/bash /Users/you/hook.sh<
      .git/.env     : >/bin/bash project-hook.sh<
      used by tool  : >/bin/bash project-hook.sh<
  ```

  - the label is padded like the other three, so the colons stay under each other
    (`.env          :`)
  - the value is what the file defines for that variable; `><` when the file doesn't define
    it (or defines it empty)
  - `shell` is what the shell had **before** the file was applied
  - no env file found (or a tracked `.env` which was refused): no such line, in no block

## 2. `--env`

```sh
tool --env               # NAME=value
tool --env export        # export NAME=value
eval "$(tool --env export)"
```

- one line for each variable of the program **which is defined** (not empty) after the env
  file was applied, with **the value the program uses**. Variables which only have their
  default are not printed. Only the variables of the program itself (its prefix), in the
  order of `--help`
- `export`: the same lines with `export ` in front. Any other argument: an error, exit code 1,
  `--env takes nothing or 'export'`
- **stdout has nothing but these lines.** Not the line about the env file, no header, no
  colors: the output is made for `eval`
- **stderr has one line, starting with `# `**, which says where the values came from:

  ```text
  # /path/project/.git/.env found and imported: TOOL_KEY, TOOL_HOOK
  # /path/project/.env found, nothing in it is a variable of tool
  # /path/project/.env is tracked by git: it is NOT read (...)
  # no env file (.git/.env, .env): only what the shell defines
  ```

- **values are quoted for a shell**: a value made only of `A-Z a-z 0-9 _ . / : @ % + = , -`
  is printed as it is, everything else in single quotes, a single quote inside as `'\''`.
  The test: `eval` of the output gives back exactly the value
- exit code 0

## How to do it

1. Read how the program reads its variables now: usually one helper (`env(name)`: the
   variable, where empty means not defined) and one list of the variables (name, default,
   description) used by `--help`. Both stay.
2. Add a module for the env file. A sketch:

   ```rust
   pub struct Loaded {
       pub file: Option<PathBuf>,                    // the file which was read
       pub values: Vec<(String, String)>,            // variables of the program found in it
       shell: HashMap<String, Option<String>>,       // what the shell had before
       pub refused: Option<String>,                  // a tracked .env, with the message
   }

   // names: the variables the program reads. Called once, the first line of main().
   pub fn load(names: &[&str]) {
       // 1. <base> (the root of the repository, walking up from the current directory)
       // 2. candidates: <git dir>/.env, then <base>/.env  (outside a repository: ./.env)
       // 3. the first one which can be read:
       //      values = parse(text) filtered to `names`
       //      <base>/.env && !values.is_empty() && tracked by git  ->  refused, stop
       //      for each (name, value): remember std::env::var(name), then std::env::set_var(name, value)
       // 4. keep the result in a static (OnceLock) for --help, --env and the first line
   }

   pub fn shell_value(name: &str) -> Option<String>   // before the file
   pub fn file_value(name: &str) -> Option<String>    // Some(""): defined empty in the file
   pub fn summary() -> Option<String>                 // "<file> found and imported: A, B"
   pub fn describe() -> String                        // the same, and the other three cases
   ```

3. `main`: `load(&names)` first. Then, in the place which dispatches the commands, print
   `summary()` (or the refusal) as the first line for the commands a person calls, and for
   nothing else (see the exceptions above).
4. `--env [export]`: `eprintln!("# {}", describe())`, then the lines. Shell quoting:

   ```rust
   fn shell_quote(value: &str) -> String {
       let plain = !value.is_empty()
           && value.chars().all(|c| c.is_ascii_alphanumeric() || "_./:@%+=,-".contains(c));
       if plain { value.to_string() } else { format!("'{}'", value.replace('\'', "'\\''")) }
   }
   ```

5. `--help`: the paragraph, the "Here: ..." line, and in every block the value line named
   after the file which was found (`.git/.env` or `.env`), see [--help page](#--help-page).
6. When the program prints long output which people pipe into `head`, check that a closed
   pipe doesn't end it with a panic message (`println!` panics on a broken pipe): the tests
   below pipe into `head -n 1`.

## The tests

Follow the layout the project already uses for its shell tests (one numbered directory for
each test, with its `test.sh`, its `.gitignore` for what the test creates, and a short
description of what it proves; everything the test creates lives in that directory).

**Two tests are required, each in its own test directory:**

**Test A: `.git/.env`.** In the directory of the test create a repository, export a
variable of the program in the test (the role of `~/.zshrc`), then write `.git/.env`:

- no env file yet: no line about it, the program uses the value of the shell
- `.git/.env` defines the variable: the first line of a command is
  `<path>/.git/.env found and imported: <NAME>`, and the program visibly works with the value
  of the file, not the one of the shell
- the same from a subdirectory of the repository
- `--env`: stdout is exactly the expected lines, stderr is exactly the `# ...` line;
  `--env export` and `eval` of it gives the value back
- `--help` shows `shell`, `.git/.env`, `used by` for that variable, the line `.git/.env` (with
  `><`) also for a variable the file doesn't define, and the "Here: ..." line; without an env
  file no block has such a line
- other commands start with the line; `--version` is still one line
- `.git/.env` **and** `.env` both exist: only `.git/.env` counts, nothing is taken from `.env`
- an empty value in the file switches the variable of the shell off
- when other programs start the program (a git filter, a hook): they see the value of the
  file too
- `--env` with a wrong argument: the error, exit code 1

**Test B: `.env`.** The same idea with `<repository>/.env` and no `.git/.env`:

- `.env` with the variable among other things of a project: imported, said in the first line,
  wins over the shell; the same from a subdirectory
- `--env` lists only the variables of the program, nothing else of that file
- `--help` has the line named `.env` in every block
- the format: double quotes, single quotes, a comment after a value, nothing expanded
- a `.env` with nothing of the program in it: no line at the commands, the shell is used,
  `--env` says on stderr that the file was found
- **a `.env` tracked by git**: not read, the message is printed, the value of the shell is
  used; the same lines in `.git/.env` are used
- a directory which is not a repository: its `.env` is read

In both tests clear every variable of the program at the start (the variables of the
developer's own shell must not leak in), and make sure an env file of the developer can't be
found above the test directory (the test directory is usually inside the repository of the
program itself: write the test so that the expected file is the one of the test).

Add a unit test for the parser of the file (comments, `export`, the three kinds of values, an
empty value, a line which is not `NAME=value`, a name which is there twice).

## Documentation and changelog

- **README**: a section about the env file (where it is looked for, the order, that it wins
  over the shell, the empty value, the format, that nothing is expanded, the first line of
  every command, the tracked `.env`), and `--env` (both forms, `eval`, stdout pure, stderr).
  Add `--env` to the list of commands.
- **Write a changelog entry for this change, in the changelog of that program.** Look first
  how the program keeps its changelog (usually `changelog.md` or `CHANGELOG.md` in the root,
  one `## <version>` section for each release, sometimes read by the release script: keep its
  format exactly). No changelog yet: create `changelog.md` in the root with one section. Add
  the entry to the section of the next release (create that section when it is not there,
  with the next version of the program, not an invented one). The entry is about this program
  and says, in its own words:
  - the env file: where it is looked for, the order, that it wins over the shell, the empty
    value, that a tracked `.env` is not read and why
  - the first line every command now prints when a file was imported, and where it is not
    printed
  - `--env` and `--env export`, with one real variable of that program as the example
  - what did not change: the variables, their defaults, their meaning; a machine without an
    env file behaves exactly as before
- Build, run the whole test suite.

## Not part of this task

- new variables, new defaults
- reading more than one file, or merging two files
- expanding variables inside the file
- writing the file (the program only reads it)

# --help page
when printing --help page all env vars this program is concerned with 
add new source in 

update from :
```


ENV_VAR1:
  gitz init: where the template of gitz.sh comes from, an url or a local file
    default       : >https://raw.githubusercontent.com/stopsopaorg/gitz/main/gitz.template.sh<
    shell         : ><
    used by gitz  : >https://raw.githubusercontent.com/stopsopaorg/gitz/main/gitz.template.sh<

ENV_VAR2:
  gitz --update: where the releases are, an url or a local directory
    default       : >https://github.com/stopsopaorg/gitz/releases<
    shell         : ><
    used by gitz  : >https://github.com/stopsopaorg/gitz/releases<

ENV_VAR3:
  false: gitz --update doesn't ask before replacing the binary
    default       : >true<
    shell         : ><
    used by gitz  : >true<

```

to format 

```


ENV_VAR1:
  gitz init: where the template of gitz.sh comes from, an url or a local file
    default       : >https://raw.githubusercontent.com/stopsopaorg/gitz/main/gitz.template.sh<
    shell         : ><
    .git/.env     : >value here<
    used by gitz  : >https://raw.githubusercontent.com/stopsopaorg/gitz/main/gitz.template.sh<

ENV_VAR2:
  gitz --update: where the releases are, an url or a local directory
    default       : >https://github.com/stopsopaorg/gitz/releases<
    shell         : ><
    .git/.env     : >value here<
    used by gitz  : >https://github.com/stopsopaorg/gitz/releases<

ENV_VAR3:
  false: gitz --update doesn't ask before replacing the binary
    default       : >true<
    shell         : ><
    .git/.env     : >value here<
    used by gitz  : >true<

```

examples above represent only formatting I want when .git/.env or .env found not exact env vars I need