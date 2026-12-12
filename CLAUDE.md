@AGENTS.md

# Claude Code specifics

- Deciding when to enter plan mode is the user's call, not yours.
- Use subagents liberally: offload research, exploration, and parallel analysis
  to keep the main context clean. Give each subagent one focused task, and fan
  out on hard problems.
- After the user corrects you, save the pattern as a `feedback` memory with a
  rule that prevents a repeat.
- Skills are opt-in: invoke one only when the user types `/name` or asks for it
  by name. Never pick a skill because a request seems to match it.
