# Windows setup scripts

- Integrate every user-facing feature into `setup.cmd` in the same change.
  Register it in `packages/<name>/package.json` as an install, configuration
  or explicit workflow. Dedicated `.cmd` shortcuts may remain available.
- Make every feature discoverable through `setup.cmd search TERM`.
  Include descriptive names, aliases, command examples, source paths and
  useful keywords in manifests so users can find each feature and its
  options without knowing the package name.
- Document the `setup.cmd` invocation and test discovery, preview and
  execution through it. Keep changes opt-in with `-Apply`. Listing,
  searching and showing packages must never apply changes.
- Use a `.cmd` file as the entry point for every user-facing task, whether
  the user starts it from Command Prompt or PowerShell.
- Keep or add `.ps1` files for implementation logic when useful. Always
  launch them through a `.cmd` script. One entry point can run multiple
  PowerShell helpers, including scripts in other repositories.
- In the README, usage messages, and instructions for users, show the
  `.cmd` command. Never ask users to run a `.ps1` file directly.
- Resolve local script paths relative to `%~dp0`, quote paths, forward
  supported arguments, and return a nonzero exit code on failure.
- Start Windows PowerShell with
  `powershell.exe -NoProfile -ExecutionPolicy RemoteSigned` so the
  execution policy applies only to the child process.

When changing a script, test through its `.cmd` entry point from outside
the repository. Check that it works with a restricted parent PowerShell
session and reports failures to the caller.
