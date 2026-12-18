return {

  {
    "echasnovski/mini.files",
    dependencies = { "echasnovski/mini.icons" },
    opts = {
      mappings = {
        go_in = "L",
        go_in_plus = "l",
      },
    },
    keys = {
      { "<leader>fe", desc = "explorer" },
    },
    config = function(_, opts)
      local minifiles = require("mini.files")
      minifiles.setup(opts)

      ---@diagnostic disable:unused-vararg
      local minifiles_toggle = function(...)
        if not minifiles.close() then
          minifiles.open(vim.api.nvim_buf_get_name(0))
          minifiles.reveal_cwd()
        end
      end
      vim.keymap.set("n", "<leader>fe", minifiles_toggle, { desc = "Explorer" })

      local map_split = function(buf_id, lhs, direction)
        local rhs = function()
          -- Make new window and set it as target
          local target_window = minifiles.get_explorer_state().target_window
          if target_window == nil then
            return
          end

          local new_target_window
          vim.api.nvim_win_call(target_window, function()
            vim.cmd(direction .. " split")
            new_target_window = vim.api.nvim_get_current_win()
          end)

          minifiles.set_target_window(new_target_window)
          minifiles.go_in({ close_on_file = true })
        end

        -- Adding `desc` will result into `show_help` entries
        local desc = "Split " .. direction
        vim.keymap.set("n", lhs, rhs, { buffer = buf_id, desc = desc })
      end

      -- Entries under the cursor, or every entry in the visual selection
      -- (leaves visual mode)
      local get_selected_entries = function()
        local buf_id = vim.api.nvim_get_current_buf()
        local from, to = vim.fn.line("v"), vim.fn.line(".")
        if from > to then
          from, to = to, from
        end

        local mode = vim.fn.mode()
        if mode == "v" or mode == "V" or mode == "\22" then
          vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "n", false)
        end

        local entries = {}
        for line = from, to do
          local entry = minifiles.get_fs_entry(buf_id, line)
          if entry ~= nil then
            table.insert(entries, entry)
          end
        end
        return entries
      end

      -- Copies the path under the cursor, or every path in the visual selection
      local copy_path = function()
        local paths = vim.tbl_map(function(e)
          return e.path
        end, get_selected_entries())
        if #paths == 0 then
          return
        end

        vim.fn.setreg("+", table.concat(paths, "\n"))
        if #paths == 1 then
          vim.notify("Copied: " .. paths[1])
        else
          vim.notify(("Copied %d paths"):format(#paths))
        end
      end

      local human_size = function(bytes)
        local units = { "B", "KiB", "MiB", "GiB", "TiB" }
        local i = 1
        while bytes >= 1024 and i < #units do
          bytes = bytes / 1024
          i = i + 1
        end
        return i == 1 and ("%d B"):format(bytes) or ("%.1f %s"):format(bytes, units[i])
      end

      local type_chars = {
        file = "-",
        directory = "d",
        link = "l",
        char = "c",
        block = "b",
        fifo = "p",
        socket = "s",
      }

      -- Resolves "user:group" through NSS (works for LDAP/sssd users too)
      local get_owners = function(paths)
        local owners = {}
        if #paths == 0 or vim.fn.has("win32") == 1 then
          return owners
        end
        -- Path is echoed back so a failing entry (e.g. broken link) only
        -- loses its own owner
        local fmt = vim.fn.has("mac") == 1 and { "-f", "%Su:%Sg\t%N" } or { "-c", "%U:%G\t%n" }
        local cmd = vim.list_extend({ "stat", "-L" }, fmt)
        table.insert(cmd, "--")
        vim.list_extend(cmd, paths)
        local ok, res = pcall(function()
          return vim.system(cmd, { text = true }):wait(2000)
        end)
        if ok and res.stdout then
          for line in res.stdout:gmatch("[^\n]+") do
            local owner, p = line:match("^([^\t]+)\t(.*)$")
            if owner then
              owners[p] = owner
            end
          end
        end
        return owners
      end

      local collect_info = function(path)
        local lstat = vim.uv.fs_lstat(path)
        if lstat == nil then
          return { path = path, missing = true }
        end
        local is_link = lstat.type == "link"
        local stat = (is_link and vim.uv.fs_stat(path)) or lstat
        local info = {
          path = path,
          name = vim.fs.basename(path),
          stat = stat,
          is_dir = stat.type == "directory",
          link_target = is_link and vim.uv.fs_readlink(path) or nil,
          perms = (type_chars[lstat.type] or "?")
            .. (vim.fn.getfperm(path) ~= "" and vim.fn.getfperm(path) or "?????????"),
          octal = ("%04o"):format(stat.mode % 0x1000),
          size = stat.size,
        }
        if info.is_dir then
          local count = 0
          for _ in vim.fs.dir(path) do
            count = count + 1
          end
          info.count = count
        end
        return info
      end

      local render_info = function(infos, owners)
        if #infos == 1 then
          local i = infos[1]
          if i.missing then
            return { "Not on disk (unsynchronized?): " .. i.path }
          end
          local title = i.name .. (i.is_dir and "/" or "")
          if i.link_target then
            title = title .. " -> " .. i.link_target
          end
          local kind = i.stat.type
          if i.count then
            kind = kind .. (" (%d item%s)"):format(i.count, i.count == 1 and "" or "s")
          end
          local size = "?"
          if i.size then
            size = i.size < 1024 and human_size(i.size) or ("%s (%d B)"):format(human_size(i.size), i.size)
          end
          if i.is_dir and i.size then
            size = size .. ", recursive"
          end
          return {
            title,
            "Type:     " .. kind,
            ("Perms:    %s (%s)"):format(i.perms, i.octal),
            "Owner:    " .. (owners[i.path] or ("%d:%d"):format(i.stat.uid, i.stat.gid)),
            "Size:     " .. size,
            "Modified: " .. os.date("%Y-%m-%d %H:%M:%S", i.stat.mtime.sec),
            "Path:     " .. i.path,
          }
        end

        local lines, total = {}, 0
        for _, i in ipairs(infos) do
          if i.missing then
            table.insert(lines, "<not on disk>  " .. vim.fs.basename(i.path))
          else
            total = total + (i.size or 0)
            table.insert(
              lines,
              ("%s  %-17s  %10s  %s  %s%s%s"):format(
                i.perms,
                owners[i.path] or ("%d:%d"):format(i.stat.uid, i.stat.gid),
                i.size and human_size(i.size) or "?",
                os.date("%Y-%m-%d %H:%M", i.stat.mtime.sec),
                i.name,
                i.is_dir and "/" or "",
                i.link_target and (" -> " .. i.link_target) or ""
              )
            )
          end
        end
        table.insert(lines, ("%d entries, %s total"):format(#infos, human_size(total)))
        return lines
      end

      -- Shows permissions, owner, size, mtime for the entry under the cursor,
      -- or for every entry in the visual selection. Directory sizes are
      -- computed recursively in the background with `dua` (falls back to `du`).
      local show_info = function()
        local infos, paths, dirs = {}, {}, {}
        for _, entry in ipairs(get_selected_entries()) do
          local info = collect_info(entry.path)
          table.insert(infos, info)
          if not info.missing then
            table.insert(paths, info.path)
            if info.is_dir then
              info.size = nil
              table.insert(dirs, info)
            end
          end
        end
        if #infos == 0 then
          return
        end

        local owners = get_owners(paths)
        local notify = function()
          vim.notify(table.concat(render_info(infos, owners), "\n"), vim.log.levels.INFO, { title = "File info" })
        end

        if #dirs == 0 then
          return notify()
        end

        -- Symlinked dirs are resolved up front: dua doesn't follow symlinks
        -- given as arguments, and du only does with -H
        local real_paths, seen = {}, {}
        for _, d in ipairs(dirs) do
          d.real_path = vim.uv.fs_realpath(d.path) or d.path
          if not seen[d.real_path] then
            seen[d.real_path] = true
            table.insert(real_paths, d.real_path)
          end
        end

        local cmd, parse
        if vim.fn.executable("dua") == 1 then
          -- Parallel scan, much faster than du on large trees. With a single
          -- input dua lists that dir's children instead of its total, so
          -- /dev/null forces one "<bytes> b <path>" line per input. Lines are
          -- sorted by size and may end in "  <N IO Errors>".
          cmd = vim.list_extend({ "dua", "-A", "-f", "bytes", "--" }, real_paths)
          table.insert(cmd, "/dev/null")
          parse = function(line)
            local n, p = line:match("^%s*(%d+) b (.*)$")
            if n then
              return tonumber(n), (p:gsub("  <%d+ IO Errors?>$", ""))
            end
          end
        else
          -- GNU du gets apparent bytes (-b); elsewhere fall back to portable
          -- disk-usage KiB (-k)
          local gnu = vim.fn.has("linux") == 1
          cmd = vim.list_extend({ "du", gnu and "-sbH" or "-skH", "--" }, real_paths)
          parse = function(line)
            local n, p = line:match("^(%d+)\t(.*)$")
            if n then
              return tonumber(n) * (gnu and 1 or 1024), p
            end
          end
        end

        local ok = pcall(vim.system, cmd, { text = true, timeout = 15000 }, function(res)
          -- Both tools exit non-zero on unreadable subdirs but still print
          -- sizes for what they could read
          local sizes = {}
          for line in (res.stdout or ""):gmatch("[^\n]+") do
            local n, p = parse(line)
            if n then
              sizes[p] = n
            end
          end
          for _, d in ipairs(dirs) do
            d.size = sizes[d.real_path]
          end
          vim.schedule(notify)
        end)
        if not ok then
          notify()
        end
      end

      local open_with_os = function()
        local entry = minifiles.get_fs_entry()
        if entry == nil then
          return
        end

        local cmd
        if vim.fn.has("mac") == 1 then
          cmd = { "open", entry.path }
        elseif vim.fn.has("win32") == 1 then
          cmd = { "cmd.exe", "/c", "start", "", entry.path }
        else
          cmd = { "xdg-open", entry.path }
        end

        vim.system(cmd, { detach = true })
      end

      vim.api.nvim_create_autocmd("User", {
        pattern = "MiniFilesBufferCreate",
        callback = function(args)
          local buf_id = args.data.buf_id
          -- Tweak keys to your liking
          map_split(buf_id, "gs", "belowright horizontal")
          map_split(buf_id, "gv", "belowright vertical")
          vim.keymap.set({ "n", "x" }, "gy", copy_path, { buffer = buf_id, desc = "Copy path" })
          vim.keymap.set("n", "go", open_with_os, { buffer = buf_id, desc = "Open with OS" })
          vim.keymap.set({ "n", "x" }, "gI", show_info, { buffer = buf_id, desc = "File info" })
        end,
      })
    end,
  },
}
