# Instruction: env vars in `--help` as a record list, not as a table

This is an instruction for an AI agent working on a command line program (Rust) whose
`--help` page lists the environment variables it reads, with the default of each, the value
defined in the shell, and the value the program really uses.

**The task: replace the table with a record list.** The data stays exactly the same, only
the layout changes.

## Why

A table in a terminal is as wide as its longest value. One long value (an url, a path, a
fingerprint) makes every row hundreds of characters wide, the terminal wraps the rows, and
the columns are gone:

```text
  variable      | default                                                             | defined in this shell                            | used by the program
 ---------------|---------------------------------------------------------------------|--------------------------------------------------|---------------------------------------------------------------------
  TOOL_KEY      |                                                                     | SHA256:uy1Sqt1sUxe+QkZye05sQOiGmtaf6rgvLf+t0fGAL | SHA256:uy1Sqt1sUxe+QkZye05sQOiGmtaf6rgvLf+t0fGAL
  TOOL_TEMPLATE | https://raw.githubusercontent.com/owner/tool/main/tool.template.sh |                                                  | https://raw.githubusercontent.com/owner/tool/main/tool.template.sh
  TOOL_CONFIRM  | true                                                                |                                                  | true

  TOOL_KEY       REQUIRED. Which key is used: the path of a key file or a fingerprint. It only names the key: the key itself has to be loaded in the agent, which signs
  TOOL_TEMPLATE  where the template of the config comes from, an url or a local file
  TOOL_CONFIRM   false: the update doesn't ask before replacing the binary
```

It is also two lists about the same variables (the values, then the descriptions), so the
reader has to jump between them.

## The format

One block for each variable, blocks separated with one empty line. In a block: the name,
what the variable is for, then the three values under each other.

```text
Environment variables (default: what the program uses when nothing is defined, shell: what
is defined in this shell, used by <program>: what this run works with; values are between
> and <):

TOOL_KEY:
  REQUIRED. Which key is used: the path of a key file or a fingerprint. It only names
  the key: the key itself has to be loaded in the agent, which signs
    default       : ><
    shell         : >SHA256:uy1Sqt1sUxe+QkZye05sQOiGmtaf6rgvLf+t0fGAL<
    used by tool  : >SHA256:uy1Sqt1sUxe+QkZye05sQOiGmtaf6rgvLf+t0fGAL<

TOOL_TEMPLATE:
  where the template of the config comes from, an url or a local file
    default       : >https://raw.githubusercontent.com/owner/tool/main/tool.template.sh<
    shell         : ><
    used by tool  : >https://raw.githubusercontent.com/owner/tool/main/tool.template.sh<

TOOL_CONFIRM:
  false: the update doesn't ask before replacing the binary
    default       : >true<
    shell         : ><
    used by tool  : >true<
```

This layout has names: a **record list**, a **definition list** (the layout of `man` pages:
the term on its own line, what belongs to it indented below), or the **expanded / vertical
display** of database clients (`\x` in psql, `\G` in mysql): one field in one line, one
record after another. Its width depends only on the single longest value, and a value which
is too long wraps alone, without destroying anything else.

## Rules

1. **One block for each variable**, in the order the program already lists them (the
   important ones first). One empty line between blocks, none inside a block.
2. **Line 1: the name and a colon**, at column 0, nothing else in that line: `TOOL_KEY:`.
   A name at column 0 followed by `:` is easy to find with the eye and with
   `grep '^TOOL_KEY:'`.
3. **Then the description**, indented with 2 spaces, **wrapped at spaces** so that no line
   of the help is longer than about 88 characters (hard limit: 100). The text itself is not
   changed. A description which fits stays in one line.
4. **Then three value lines**, indented with 4 spaces, always all three, always in this
   order, the labels padded so the colons are under each other:

   ```text
       default       : >...<
       shell         : >...<
       used by tool  : >...<
   ```

   - `default`: what the program uses when nothing is defined
   - `shell`: what is defined in the shell the program was started from
   - `used by <program>`: what this run really works with (the name of the program in the
     label, pad the three labels to the longest one)
5. **Every value between `>` and `<`**, also an empty one: `><`. So an empty value, and
   spaces at the beginning or at the end of a value, are visible. A value is never
   truncated and never wrapped by the program: the terminal wraps it when it has to.
6. **One sentence above the list** says what the three labels mean and that values are
   between `>` and `<` (see the example). No table header, no separator lines, no `|`,
   no box-drawing characters, no colors needed.
7. **Nothing is lost and nothing is added**: the same variables, the same defaults, the same
   descriptions, the same rule for "defined" the program already has (e.g. when it treats an
   empty variable as not defined, `shell` shows `><`).
8. If the program prints the same data somewhere else as a table (another command, an
   error message), change it there the same way.

## How to do it

1. Find the function which builds the table (search the source for the header words of the
   table, e.g. `"default"`, and for the place where column widths are computed). Usually it
   is one function called from the help text.
2. Replace it with a function which builds the list. No new dependency is needed. A sketch:

   ```rust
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

   fn vars_list() -> String {
       let mut out = Vec::new();
       for var in &VARS {
           let defined = env(var.name);                 // the rule the program already has
           let used = defined.clone().unwrap_or_else(|| var.default.to_string());
           out.push(format!("{}:", var.name));
           for line in wrap(var.about, 84) {
               out.push(format!("  {line}"));
           }
           out.push(format!("    default       : >{}<", var.default));
           out.push(format!("    shell         : >{}<", defined.unwrap_or_default()));
           out.push(format!("    used by tool  : >{used}<"));
           out.push(String::new());
       }
       out.pop();                                       // no empty line after the last block
       out.join("\n")
   }
   ```

   When the "used" value is computed in a more involved way than "defined, else default"
   (old names of variables, values from a config file), keep that logic as it is: only the
   printing changes.
3. Remove what is not used any more (the code which computed column widths).
4. Put the one sentence of rule 6 above the list in the help text.
5. **Update the tests** which look at the old table (search the tests for `|` and for the
   header words). Test the new format with:
   - the whole block of one variable, once with the variable defined and once not:

     ```sh
     TOOL_CONFIRM=false tool --help | grep -A 4 '^TOOL_CONFIRM:'      # 4 = lines of the description + 3
     ```

   - no line of the help longer than 100 characters, with no variable of the program
     defined in the test (values come from the shell and may be long):

     ```sh
     tool --help | awk 'length > 100' | wc -l        # expect 0
     ```

   - nothing of the table left: no `---|` in the output
6. **Update the documentation** which calls it a table (README, changelog, comments in the
   source).
7. **Write a changelog entry for this change, in the changelog of that program.** Look first
   how the program keeps its changelog (usually `changelog.md` or `CHANGELOG.md` in the
   root, one `## <version>` section for each release, sometimes read by the release script:
   keep its format exactly). No changelog yet: create `changelog.md` in the root with one
   section. Add the entry to the section of the next release (create that section when it
   is not there, with the next version of the program, not an invented one). The entry is
   about this program and says, in its own words:
   - what changed for the user: the env vars in `--help` are a list of blocks, not a table,
     and why (a table wraps into something unreadable in a terminal)
   - the new format, shown with one real variable of that program as an example block
   - what did not change: the variables, their defaults, their meaning
   - anything else which had to change with it in that program (another command which
     printed the same table, a test helper, a document)
8. Build, run the whole test suite, and look at the real output once in a terminal 80
   columns wide.

## Not part of this task

- the rest of the help page (the list of commands and their descriptions)
- the names, defaults and meaning of the variables
- colors
