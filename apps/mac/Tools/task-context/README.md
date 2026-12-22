# task-context

keeps `<task>/context/context.md` up to date with the task's meetings.

pick `update-context` in settings › meetings › *after a meeting is saved, run*. it needs [claude code](https://claude.com/claude-code), logged in. **the whole transcript goes to claude**, on whatever account it is logged in with. a meeting under no task is not sent anywhere.

each meeting gets one block, in date order, under `## meetings`:

- what was decided, what somebody said they changed, what was asked for, who does what, and what is still open, each with its time in the transcript
- a link to the transcript
- a line saying nobody has checked it

## what it does to the file

- it writes only between `<!-- meeting: … -->` and `<!-- /meeting: … -->`. the rest is yours.
- move a meeting to another task and its block goes along, with any corrections you made in it.
- take a meeting off its task and its block goes.
- transcribe a meeting again and its block is written again, corrections included.
- delete a transcript and its block stays.

claude is run with no tools, so nothing said in a call can make it do anything but fill in the lists. a wrong line is still possible: check before you act on one.

when claude cannot be reached the block says `not read yet` and why, and settings shows the hook failed. run it again by hand:

```sh
./update-context path/to/task/context/meetings/2026-08-14-1430-zoom.md
```

`MUNINN_CLAUDE` names another claude to run. the tests need neither: `python3 test_update_context.py`.
