local function reload_workspace(bufnr)
  local clients = vim.lsp.get_clients({ bufnr = bufnr, name = "rust_analyzer" })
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
end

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
  if sysroot.code == 0 and sysroot.stdout then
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

local settings = {
  lens = {
    debug = { enable = true },
    enable = true,
    implementations = { enable = true },
    references = {
      adt = { enable = true },
      enumVariant = { enable = true },
      method = { enable = true },
      trait = { enable = true },
    },
    run = { enable = true },
    updateTest = { enable = true },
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
      local workspace_root = output.stdout
        and vim.json.decode(output.stdout).workspace_root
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
    ["rust-analyzer.runSingle"] = function(command)
      local r = command.arguments[1]
      local cmd = { "cargo", unpack(r.args.cargoArgs) }
      if r.args.executableArgs and #r.args.executableArgs > 0 then
        vim.list_extend(cmd, { "--", unpack(r.args.executableArgs) })
      end

      local result =
        vim.system(cmd, { cwd = r.args.cwd, env = r.args.environment }):wait()
      if result.code == 0 then
        vim.notify(result.stdout, vim.log.levels.INFO)
      else
        vim.notify(result.stderr, vim.log.levels.ERROR)
      end
    end,
  },
  on_attach = function(_, bufnr)
    vim.api.nvim_buf_create_user_command(bufnr, "LspCargoReload", function()
      reload_workspace(bufnr)
    end, { desc = "Reload current cargo workspace" })
  end,
}
