# Test 010: the example, automated

`example/auto.sh` is the guide `example/SUMMARY.md` as one script: 31 steps, each a command
of the guide followed by checks of what really happened (the files on both sides, the keys in
the ssh-agent). It is the script to run by hand whenever one wants to see that gitz still
does what it promises: init, add, the push which is stopped without the key, the remote which
stores the files encrypted, a second clone, the guards, rekey compared with
`ssh-keygen -lf ... | cut -d " " -f 2`.

Run by a person it uses the ssh-agent of the terminal. **Here it runs with the private agent
of the test**, so nothing of the developer is touched. The test checks:

- it ends with exit code 0, went through all 31 steps and printed `all 31 steps passed`
  (its whole output is kept in `tmp/auto.log`; after a failure the line `auto.sh error:
  step N: ...` is shown by the test)
- it ends clean: the two keys it loaded are out of the agent again
- what it left in `example/tmp/`: the remote stores `.env` encrypted, both clones have the
  same plain file
