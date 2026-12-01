# Issue tracker: Motions into the Trusted system

For agent skills that publish, fetch or work tickets. This repo's work is tracked as tasks in the
Trusted system, the human's own Taskwarrior; the `itj-gtd` skill describes it. An agent reads it but
never writes it: it asks for a change by filing a Motion, which the human approves or rejects in
Docket's TUI, and closes a task with a commit trailer, which the human's push carries out.

## When a skill says "publish to the issue tracker"

File a Motion that adds the task, with words as `task add` takes them: `itj-docket move --reason
"..." -- add <description> +cotn_modding`. Put a multi-line body in `--reason`. Give `effort:` and
`unblocks:` when you know them, `depends:<uuid>,...` for the tasks that must finish first, and a
`--annotation` option for each note the new task should carry, such as a finding. One Motion per
ticket.

## When a skill says "fetch the relevant ticket"

Read the task, with its annotations, from the Trusted system as `itj-gtd` says; a ticket is named by
its task's UUID.

## Closing, editing and blocking

File a Motion for each change, as `task` takes it: `modify <uuid> <word>...`, `annotate <uuid>
<text>` or `done <uuid>`. One `modify` Motion may carry several words, such as `effort:delegable
unblocks:me depends:<uuid>`, and the human approves or rejects them together. `itj-docket move --help` lists the
words.

To close a task, end the commit that finishes it with an `ITJ-GTD: <uuid>` trailer, using the task's
full UUID from the Trusted system, one trailer per task. The commit that finishes a parent's last
blocker carries the parent's trailer too: a parent never completes on its own. When the human pushes
`mainline` to a named remote, the push hook completes the named tasks in dependency order. The hook
refuses every push from the agent sandbox, so the push is the human's. File a `done` Motion only for
a task whose work lands without a commit.

## Pull requests as a triage surface

**PRs as a request surface: no.** _(`/triage` reads this flag.)_
