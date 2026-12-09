return {
  "ibhagwan/smartyank.nvim",
  event = "BufReadPost",
  keys = {
    { "y", desc = "yank" },
  },
  opts = {
    highlight = { enabled = false },
    -- Always send OSC 52, not only when $SSH_CONNECTION is set: terminals that
    -- Herdr runs on a remote machine (herdr-core) have no SSH_CONNECTION, so
    -- without this a yank only reaches that machine's clipboard, not the one
    -- in front of you. In tmux the copy goes out via `tmux set-buffer -w`.
    osc52 = { silent = true, ssh_only = false },
  },
}
