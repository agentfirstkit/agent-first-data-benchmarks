// Loaded only by Pi in the disposable, non-interactive Windows guest.
// Pi launches a new powershell.exe for each tool call. A hidden Windows
// process gets a fresh code page, even when its parent already uses UTF-8.
// Inherit the task's console so parser errors use UTF-8 before any code runs.
const childProcess = require("node:child_process");
const { syncBuiltinESMExports } = require("node:module");
const { win32 } = require("node:path");

const spawn = childProcess.spawn;
childProcess.spawn = function (file, args, options) {
    if (options?.windowsHide && win32.basename(file).toLowerCase() === "powershell.exe" &&
        Array.isArray(args) && args.at(-2) === "-Command") {
        options = { ...options, windowsHide: false };
        // Windows PowerShell 5.1 pipes text to native programs as ASCII even
        // with a UTF-8 console. Keep Pi's prefix and all source line numbers.
        args = [...args.slice(0, -1), "$OutputEncoding=[Text.UTF8Encoding]::new($false); " + args.at(-1)];
    }
    return spawn(file, args, options);
};
syncBuiltinESMExports();
