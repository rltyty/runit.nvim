# runit.nvim
A Neovim plugin for one-click code execution

## INTRODUCTION

This plugin makes running code in the editor's current buffer lightning-fast
and incredibly easy. It supports a wide range of popular programming languages,
including C, Java, Python, Go, JavaScript, Perl, Shell, Lua, R, R Markdown,
and many more.

## Usage


|Command        |Default key mapping|Description|
|--------|-------------------           |-----------|
|`:RunBuf`| `<F4>`         |  Run the code|
| `:RunBufArgs` | `<F16>` (`SHIFT+<F4>` or `<S-F4>`) |Run the code with arguments|


After starting execution in Neovim's command-line mode, the command string is
automatically copied to the system clipboard. This allows users to paste
the command into a terminal and execute it outside Neovim.

## Installation

Using [lazy.nvim](https://github.com/folke/lazy.nvim)

```lua
  {
    'rltyty/runit.nvim',
    config = function()
      require("runit").setup()
    end
  },
```

## CONFIGURATION

- Default options

```lua
-- Default options
M.opts = {
  key = true,             -- false: disable key mapping
  run_key = "<F4>",
  run_args_key = "<F16>", -- run with args input. <F-16> instead of <S-F4>
  src_prefix = "src",
  test_prefix = "src",
}
```

- Disable key mapping,

```lua
  require("runit").setup({
    key = false,
  })
```

- Change key mapping,

```lua
  require("runit").setup({
    run_key = "<F2>",
    run_args_key = "<F14>",
  })
```

- Project specific settings

Create a `.nvim.lua` (See `h: exrc`) under the project root directory.

```lua
  require("runit").setup({
    run_key = "<F2>",
    src_prefix = "source"
    test_prefix = "test"
  })
```

## Features

- Maven POM support: auto-resolves and caches classpath for running Java classes

## FAQ

### Multi-process Output Ordering Issues

`Runit` runs programs in Neovim's command-line mode, and you may occasionally
notice that the output appears in an "unexpected" order.

For example, consider the following C program. You might expect the output of
`date` to appear after the welcome message, but that's not always what happens.

```c
...
printf("Main process says hi\n");
system("date");
// do some other stuff
...
```
- Running in Neovim
```sh
:!./Debug/test/a.out
Fri Aug 15 14:33:00 CST 2025
Main process says hi
```

- Running in a terminal,
```sh
> ./Debug/test/a.out
Main process says hi
Fri Aug 15 14:42:55 CST 2025
```

**Reason for the Discrepancy**

The C standard library typically determines a stream's buffering mode based on
the nature of the underlying I/O resource. A stream connected to a terminal
(i.e., a TTY, typically represented by a character special file) is usually
line-buffered, whereas a stream connected to a regular file or a pipe is
usually fully-buffered.

When a process is executed in Neovim's command mode, the underlying I/O
resource associated with its C standard I/O stream is a pipe rather than a
TTY. Therefore, the `stdout` stream used here is typically fully-buffered.

In the C program above, the `printf(3)` message ends with `\n`, which normally
triggers a buffer flush when `stdout` is line-buffered (as is typically the
case when the program is executed in a terminal). Flushing the stream sends
its buffered data from user space to the underlying I/O resource, typically by
invoking the `write(2)` system call with the associated file descriptor (on
POSIX systems).

However, in Neovim, `stdout` is fully-buffered, so `\n` has no special effect
as it does in a line-buffered stream. Thus, the buffered output remains in
user-space memory until the buffer is full, an explicit call to `fflush(3)` is
made, or the program terminates normally. During normal termination, `exit(3)`
flushes pending output and closes all open C standard I/O streams. Any file
descriptors that remain open, such as those opened directly with `open(2)` and
not associated with a C stream, are closed by the kernel when the process
terminates.

Meanwhile, `system(3)` invokes a command processor (typically `/bin/sh`) to
execute the specified command. On POSIX systems, this behaves as if a child
process were created using `fork(2)`, followed by execution of the command
processor using `execve(2)`. The child inherits copies of its parent's open
file descriptors, including `STDOUT_FILENO`, which still refers to the same
underlying pipe. It also initially inherits copies of the parent's user-space
memory, including the `stdout` stream and its buffer, through `fork(2)` (with
copy-on-write semantics).

However, when `execve(2)` loads the new program, say `date`, the child's
process image is replaced. Its previous user-space memory, including the
inherited C library stream buffers, is discarded. `date` starts with fresh
runtime state and new standard I/O streams. When it terminates normally, its
pending output is flushed, making it visible through the pipe.

Meanwhile, the parent's buffered message remains in its own memory. Only after
`system(3)` returns does the parent continue execution. Since `system(3)`
waits for the command processor to finish before returning (typically using
`waitpid(2)`), the command's output reaches the pipe before the parent
eventually flushes its own buffer upon termination.

This explains why the output order appears "unexpected": the `date` output
appears first, followed by the welcome message. In reality, this is exactly
what the buffering rules and process execution order dictate.

The same behavior can also occur when you redirect the program's output to a
regular file.

```sh
> ./Debug/test/a.out > log
> cat log
Sat Aug 16 12:16:05 CST 2025
Main process says hi
```

If you do need the "expected" order, either run the program in a terminal or
**change** the code:

- Option 1 : Explicitly flush `stdout` before calling `system(3)`

```c
printf("Main process says hi\n");
fflush(stdout);
system("date");
```

- Option 2: Disable buffering for `stdout`

Must be called before any I/O on `stdout`, typically at the start of `main()`.

```c
setvbuf(stdout, NULL, _IONBF, 0);
```

