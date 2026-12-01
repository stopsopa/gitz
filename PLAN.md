I've linked particular directory leading to other project __linked/STOPSOPA__gits

inspect that project, feel free to inspect whatever you like

start from tests and implementation in 

__linked/STOPSOPA__gits/target
__linked/STOPSOPA__gits/src
then also plan and all *.md files

__linked/STOPSOPA__gits/*.md

look aroudn in general implementation

So the tool is pretty advanced storage system of files across the system

I would like to reuse some ideas from there but build something different

I would like to have map like gits uses in the form of gits.sh

with this bash list
in theform of 

```

cat <<EEE > .git/gits.sh
#!/bin/bash

GITS_TARGETDIR="${D}"

GITS_LIST=(
    "gits.sh::\$GITS_TARGETDIR/gits.sh"
    "xx.ts::\${GITS_TARGETDIR}/xx.ts"
    "../test.txt::\$GITS_TARGETDIR/test.txt"

    # comment between elements
    "../with space.txt::\$GITS_TARGETDIR/sub dir/with space.txt"
    "~/.config/h.conf::\$GITS_TARGETDIR/home/h.conf"
)
EEE
```

but I would like to put it in either

.git/gitz.sh
or
gitz.sh

firt program shold look in .git/gitz.sh
and then gitz.sh in current working directory

gitz --init should create in .git/gitz.sh

from the template it will always pull online from github (this repository)

The idea is to have similar list (not map) of source files in similar array, there is no need for TARGET

And we would have these files stored locally as they are but when we push we should encrypt on remote

I would use encryption style as we have in gits repository which means it will reflect only changed lines and it would have to have detection of binary files and encode them the way gits encodes them

we also need way to rekey (that is important one) (we have to create similar tests testing against real git  repositories - create repo in test directory and then next to it another repo and configure them to one to be local and the othe one to be remote, and in test inspect final structure of file on both sides after push and pull (for testing follow 'bash-tests' skill)

also implement way of relesing like in other xx project __linked/STOPSOPA__xx/UPDATE_IMPLEMENTATION.md (how --update argument shold work)

releasing should be done like in  (see xx skill)

__linked/STOPSOPA__xx/xx.ts
__linked/STOPSOPA__xx/xx.ts
both leads to 
__linked/STOPSOPA__xx/tag.sh
and 
__linked/STOPSOPA__gits/tag.sh

this script creates tag and github action releases on new tag

pay attention how we present release in github (with checksum commands presented ready to copy and use)

also see how we present process of installation in both projects in their corresponding README.md

The only thing I don't know yet is if it is possible to use that tool on git hooks on push and on pull

and the tool should have command

gitz --hooks

which would check and mount hooks
also we have to have command

gitz --add [path to directroy or file] and that would add automatically to .git/gitz.sh or gitz.sh which ever is found first

(btw when program at any poitn finds both .git/gitz.sh and gitz.sh) present at any moment it should stop exit 1 with clear message that it is not allowed to have two it causes ambiguity

password should be taken from ssh-agent (crete group of GITZ_....) env vars I will have to define for it to be able to select right key from ssh-agent

when these env vars are not present all commands should fail except gitz --init and gitz --help

we need also gitz --version

also run gits --help and think what we can borrow from there. I think the idea of presenting env vars gitz will work with in the table : default, env var defined and final value used by the program next to each other is good idea

we don't need sophisticated system of events like in gits

git push and git pull when gitz will be used internally should clarly signal what files are encoded 

we need aslo 

gitz status

which will list all files remotely encoded and with what key 


for this tool I need directory 'example' like in __linked/STOPSOPA__gits/examples

with general overview with most demonstrable examples to recreate locally manually to observe tool in action

__linked/STOPSOPA__gits/examples/SUMMARY.md

but also automated script like in __linked/STOPSOPA__gits/examples/encrypt_os_ssh_agent/auto.sh which once ran will run through these scenarios automatically with clear labels around each step (using bash-tests skill tools internally) - I need for sure that. I have to have script which I can alway call and see if all is fine (that is beyond reular tests). This script meant to represent main paths user will cover learning this tool. so using --init, then adding with --add, then observing on the other end if all is encoded indeed

generating keys, adding to ssh-add then missing (not added to ssh-add) shold be detected in gitz and it should stop git push with clear message

then procedure to rekey with observation with gitz status and comparing to KEY2="$(ssh-keygen -lf keys/our_key.pub | cut -d " " -f 2)" against our key (before and after)


let's first discuss how we can handle attaching to git hooks if it would be possible to attach globally once? and make git work this way

if given repostiory locally have .git/gitz.sh or gitz.sh then activate encryption behaviour using global hooks and if config ile not present then just don't do anything with gitz and allow git to work as normal

but even in that stage when both .git/gitz.sh and gitz.sh both detected it should stop git push or git pull
