-- runit.nvim
-- Author: rltyty <except10n.rlt@gmail.com>
-- Version: 1.0

--
-- Run the code in the current buffer or its corresponding executable.
--
local M = {}

-- Logic
local engines = {
  -- script like
  lua = 'lua',
  py = 'python',
  sh = 'sh',
  pl = 'perl',
  go = 'go run', -- Go is a compiled language, but `go run *.go` is a trick
  js = 'node',
  mjs = 'node',
  r = 'Rscript',

  -- script like, but complicated
  rmd = 'rmarkdown',

  -- executable, compilation required before run it
  c = 'c',
  cpp = 'c',
  java = 'java', -- JEP 330, Java 11, Launch Single-File Source-Code Programs
}

local cmd_strs = {}

cmd_strs.c = function()
  local targets = { 'Debug', 'Release', 'debug', 'release', 'build' }
  local binpath = vim.fn.fnamemodify(vim.fn.expand("%:r"), ":.")
  local root = vim.fs.root(0, targets)
  if root then
    for _, t in ipairs(targets) do
      local s = vim.uv.fs_stat(root .. '/' .. t)
      if s and s.type == 'directory' then
        if vim.startswith(binpath, M.opts.src_prefix) then
          binpath = vim.fn.fnamemodify(
            binpath, ':s?^' .. M.opts.src_prefix .. '/?' .. t .. '/?')
        else
          binpath = t .. '/' .. binpath
        end
        break
      end
    end
  else -- just simple code in flat structure without build targets
    -- if a path has no '/', then pathes in PATH are used to search
    if not string.find(binpath, '/') then
      binpath = './' .. binpath
    end
  end
  return binpath
end

local _cp_cache = {}

local function clear_cp_for_root(root)
  if root and _cp_cache[root] then
    _cp_cache[root] = nil
    vim.notify("Maven classpath cache cleared.", vim.log.levels.INFO, { title = "runit:java" })
  end
end

local function buf_to_java_class(bufnr)
  local path = vim.api.nvim_buf_get_name(bufnr or 0)
  if path == "" or not path:match("%.java$") then
    return nil
  end

  local normalized = path:gsub("\\", "/")
  local rel = normalized:match("src/[^/]+/java/(.+)%.java$")
  if rel then
    return rel:gsub("/", ".")
  end

  -- Fallback if opened relative to project root without src/<set>/java/
  local rel_cwd = vim.fn.fnamemodify(path, ":."):gsub("%.java$", "")
  return rel_cwd:gsub("/", ".")
end

-- automatically invalidates the cache whenever pom.xml is updated
vim.api.nvim_create_autocmd("BufWritePost", {
  pattern = "pom.xml",
  callback = function(ev)
    clear_cp_for_root(vim.fs.dirname(ev.file))
  end,
})

cmd_strs.java = function()
  local pom_file = vim.fs.find("pom.xml", { path = vim.fn.expand("%:p:h"), upward = true })[1]

  if pom_file then
    local root = vim.fs.dirname(pom_file)
    local mtime = vim.fn.getftime(pom_file)

    local function get_maven_classpath()
      local entry = _cp_cache[root]
      if not entry or entry.mtime ~= mtime then -- cache miss or pom.xml modified externally
        vim.notify("Maven classpath retrieved and cached...", vim.log.levels.INFO, { title = "runit:java" })
        local cmd = "mvn -f " .. vim.fn.shellescape(pom_file)
          .. " dependency:build-classpath -DforceStdout 2>&1 | grep '^/'"
        local cp = vim.fn.system(cmd):gsub("\n", "")
        entry = { cp = cp, mtime = mtime }
        _cp_cache[root] = entry
      end
      return entry.cp
    end

    local full_cp = table.concat({
      root .. "/target/classes",
      root .. "/target/test-classes",
      get_maven_classpath(),
    }, ":")

    local cls = buf_to_java_class()
    if not cls then
      return nil
    end
    return table.concat({ "java", "-cp " .. vim.fn.shellescape(full_cp), cls }, " ")
  else
    return table.concat({ "java", "-cp .", "%" }, " ") -- JEP 330: Launch Single-File Source-Code Programs
  end
end

cmd_strs.rmarkdown = function()
  return 'Rscript -e "rmarkdown::render(\'' .. vim.fn.expand '%' .. '\')"'
end

cmd_strs.script = function(e)
  return e .. ' ' .. vim.fn.expand '%'
end

local run_buf = function()
  vim.fn.setreg('c', '')            -- clear named register "c
  local engine = engines[string.lower(vim.fn.expand '%:e')]
  if not engine then
    return
  end
  local cmd = nil
  if engine == 'c' then             -- run c executable
    cmd = cmd_strs.c()
  elseif engine == 'java' then      -- run java class or code (JEP 330)
    cmd = cmd_strs.java()
  elseif engine == 'rmarkdown' then -- run Rscript
    cmd = cmd_strs.rmarkdown()
  else                              -- run normal script
    cmd = cmd_strs.script(engine)
  end

  if not cmd then
    return false
  end

  -- copy the cmd string to the system clipboard in case user
  -- may want to run it in the terminal outside Neovim
  vim.fn.setreg('+', cmd)

  local nvim_cmd = '!' .. cmd
  -- copy the cmd string to the named register 'c' for later use
  vim.fn.setreg('c', nvim_cmd)

  return true
end

local function run_buf_no_args()
  if not run_buf() then
    return
  end
  vim.cmd(":" .. vim.fn.getreg("c"))
end

local function run_buf_args()
  if not run_buf() then
    return
  end
  vim.api.nvim_feedkeys(":" .. vim.fn.getreg("c") .. " ", "n", false)
end

-- Module
--

-- Default options
M.opts = {
  key = true,             -- false: disable key mapping
  run_key = "<F4>",
  run_args_key = "<F16>", -- run with args input. <F-16> instead of <S-F4>
  src_prefix = "src",
  test_prefix = "src",
}

-- Configuration
function M.setup(user_opts)
  M.opts = vim.tbl_extend("force", M.opts, user_opts or {})
  M.create_commands()
  M.setup_keymap()
end

-- create RunBuf* commands
function M.create_commands()
  vim.api.nvim_create_user_command("RunBuf", run_buf_no_args,
  { desc = "Run buffer code" })
  vim.api.nvim_create_user_command("RunBufArgs", run_buf_args,
  { desc = "Run buffer code (args)" })
end

-- Key map
function M.setup_keymap()
  if M.opts.key == false then return end
  if M.opts.run_key and M.opts.run_key ~= "" then
    vim.keymap.set("n", M.opts.run_key, '<Cmd>RunBuf<CR>',
      { desc = "Run buffer code", noremap = true, silent = true, })
  end
  if M.opts.run_args_key and M.opts.run_args_key ~= "" then
    vim.keymap.set("n", M.opts.run_args_key, '<Cmd>RunBufArgs<CR>',
      { desc = "Run buffer code (args)", noremap = true, silent = true, })
  end
end

return M
