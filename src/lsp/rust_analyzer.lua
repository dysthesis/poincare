-- Files in Cargo/rustup caches and the toolchain sources join the latest
-- rust_analyzer client instead of starting a server per library.
local function is_library(fname)
  local user_home = vim.fs.normalize(vim.env.HOME)
  local cargo_home = os.getenv("CARGO_HOME") or user_home .. "/.cargo"
  local rustup_home = os.getenv("RUSTUP_HOME") or user_home .. "/.rustup"

  local sysroot_src
  local sysroot = vim
    .system(
      { "cargo", "-Z", "unstable-options", "rustc", "--print", "sysroot" },
      { text = true }
    )
    :wait()
  if sysroot.code == 0 then
    sysroot_src =
      vim.fs.joinpath(vim.trim(sysroot.stdout), "lib/rustlib/src/rust/library")
  end

  for _, dir in ipairs({
    rustup_home .. "/toolchains",
    cargo_home .. "/registry/src",
    cargo_home .. "/git/checkouts",
    sysroot_src,
  }) do
    if vim.fs.relpath(dir, fname) then
      local clients = vim.lsp.get_clients({ name = "rust_analyzer" })
      return #clients > 0 and clients[#clients].config.root_dir or nil
    end
  end
end

local lsp = require("lsp")

-- Debug builds the same target with JSON messages to find the executable.
local function cargo(runnable, debug)
  local a = runnable.args
  local cmd = { "cargo", unpack(a.cargoArgs) }
  if debug then
    table.insert(cmd, 3, "--message-format=json")
    if cmd[2] == "run" then
      cmd[2] = "build"
    else
      table.insert(cmd, 3, "--no-run")
    end
  elseif a.executableArgs and #a.executableArgs > 0 then
    vim.list_extend(cmd, { "--", unpack(a.executableArgs) })
  end
  local env = a.environment
  return { cmd = cmd, cwd = a.cwd, env = env and next(env) and env or nil }
end

-- One bottom terminal, reused per run; deleting the old buffer kills its job
-- and focus stays in the code window.
local term = {}
local function run_in_terminal(cmd, cwd, env)
  local old = term.buf
  term.buf = vim.api.nvim_create_buf(false, true)
  if term.win and vim.api.nvim_win_is_valid(term.win) then
    vim.api.nvim_win_set_buf(term.win, term.buf)
  else
    term.win = vim.api.nvim_open_win(
      term.buf,
      false,
      { split = "below", win = -1, height = 12 }
    )
  end
  vim.api.nvim_buf_call(term.buf, function()
    vim.fn.jobstart(cmd, { term = true, cwd = cwd, env = env })
  end)
  if old and vim.api.nvim_buf_is_valid(old) then
    vim.api.nvim_buf_delete(old, { force = true })
  end
end

-- Other lens kinds are enabled by default.
local settings = {
  lens = {
    references = {
      adt = { enable = true },
      enumVariant = { enable = true },
      method = { enable = true },
      trait = { enable = true },
    },
  },
}

---@type vim.lsp.Config
return {
  cmd = { "rust-analyzer" },
  filetypes = { "rust" },
  -- lang/init.lua enables this config only when cargo is executable too.
  root_dir = function(bufnr, on_dir)
    local fname = vim.api.nvim_buf_get_name(bufnr)
    local reused_dir = is_library(fname)
    if reused_dir then
      on_dir(reused_dir)
      return
    end

    local cargo_crate_dir = vim.fs.root(fname, { "Cargo.toml" })
    if cargo_crate_dir == nil then
      on_dir(vim.fs.root(fname, { "rust-project.json", ".git" }))
      return
    end

    local cmd = {
      "cargo",
      "metadata",
      "--no-deps",
      "--format-version",
      "1",
      "--manifest-path",
      cargo_crate_dir .. "/Cargo.toml",
    }
    vim.system(cmd, { text = true }, function(output)
      if output.code ~= 0 then
        vim.schedule(function()
          vim.notify(
            ("[rust_analyzer] cmd failed with code %d: %s\n%s"):format(
              output.code,
              table.concat(cmd, " "),
              output.stderr
            )
          )
        end)
        return
      end
      local workspace_root = vim.json.decode(output.stdout).workspace_root
      on_dir(
        workspace_root and vim.fs.normalize(workspace_root) or cargo_crate_dir
      )
    end)
  end,
  capabilities = {
    experimental = {
      serverStatusNotification = true,
      commands = {
        commands = {
          "rust-analyzer.showReferences",
          "rust-analyzer.runSingle",
          "rust-analyzer.debugSingle",
        },
      },
    },
  },
  settings = { ["rust-analyzer"] = settings },
  -- rust-analyzer reads its configuration from initializationOptions:
  -- https://github.com/rust-lang/rust-analyzer/blob/eb5da56d839ae0a9e9f50774fa3eb78eb0964550/docs/dev/lsp-extensions.md?plain=1#L26
  init_options = settings,
  commands = {
    ["rust-analyzer.runSingle"] = lsp.rerunnable(function(command)
      local c = cargo(command.arguments[1], false)
      run_in_terminal(c.cmd, c.cwd, c.env)
    end),
    ["rust-analyzer.debugSingle"] = lsp.rerunnable(function(command)
      local runnable = command.arguments[1]
      local c = cargo(runnable, true)
      vim.notify("Building " .. runnable.label)
      vim.system(c.cmd, { cwd = c.cwd, env = c.env, text = true }, function(out)
        -- Compiler errors arrive on stdout as JSON, not on stderr.
        local program, errors = nil, {}
        for line in vim.gsplit(out.stdout or "", "\n", { trimempty = true }) do
          local ok, msg = pcall(vim.json.decode, line)
          if ok and msg.reason == "compiler-artifact" and msg.executable then
            program = msg.executable
          elseif ok and msg.reason == "compiler-message" then
            errors[#errors + 1] = msg.message.level == "error"
                and msg.message.rendered
              or nil
          end
        end
        vim.schedule(function()
          if out.code ~= 0 or not program then
            local text = #errors > 0 and table.concat(errors) or out.stderr
            return vim.notify(text or "", vim.log.levels.ERROR)
          end
          require("debugger").start({
            program = program,
            args = runnable.args.executableArgs,
            cwd = c.cwd,
          })
        end)
      end)
    end),
    ["rust-analyzer.showReferences"] = lsp.show_references,
  },
  on_attach = function(_, bufnr)
    vim.api.nvim_buf_create_user_command(bufnr, "LspCargoReload", function()
      local clients =
        vim.lsp.get_clients({ bufnr = bufnr, name = "rust_analyzer" })
      for _, client in ipairs(clients) do
        vim.notify("Reloading Cargo Workspace")
        ---@diagnostic disable-next-line:param-type-mismatch
        client:request("rust-analyzer/reloadWorkspace", nil, function(err)
          if err then
            error(tostring(err))
          end
          vim.notify("Cargo workspace reloaded")
        end, 0)
      end
    end, { desc = "Reload current cargo workspace" })
  end,
}
