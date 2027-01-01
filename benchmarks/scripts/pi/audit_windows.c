/* Windows companion to audit-cli.sh. Preserve the raw command line, standard
 * handles and exit code. Keep no data values, filenames or command lines. */
#include <windows.h>
#include <stdio.h>
#include <wchar.h>

static const char *operation(int n, wchar_t **v) {
    int i;
    if (n >= 2 && !wcscmp(v[0], L"shell") && !wcscmp(v[1], L"step")) {
        for (i = 2; i < n && wcscmp(v[i], L"--"); i++) {}
        if (i == n) return "shell";
        v += i + 1;
        n -= i + 1;
    }
    for (i = 0; i < n && wcscmp(v[i], L"--"); i++)
        if (!wcscmp(v[i], L"--help") || !wcscmp(v[i], L"--version") ||
            !wcscmp(v[i], L"--docs")) return "discovery";
    if (!n) return "other";
#define OP(index, name) if (n > index && !wcscmp(v[index], L##name)) return name
    OP(0, "read"); OP(0, "type"); OP(0, "query"); OP(0, "count");
    OP(0, "keys"); OP(0, "paths"); OP(0, "summarize"); OP(0, "merge"); OP(0, "path");
    if (!wcscmp(v[0], L"text")) {
        OP(1, "replace"); OP(1, "find"); OP(1, "lines");
    } else if (!wcscmp(v[0], L"file")) {
        if (n > 1 && !wcscmp(v[1], L"stage")) return "batch_copy";
        OP(1, "list"); OP(1, "guard"); OP(1, "copy"); OP(1, "rename"); OP(1, "remove"); OP(1, "trash");
    } else if (!wcscmp(v[0], L"plan") && n > 1 && !wcscmp(v[1], L"apply")) {
        return "plan_apply";
    } else {
        OP(0, "get"); OP(0, "set"); OP(0, "add"); OP(0, "edit"); OP(0, "unset");
        OP(0, "object"); OP(0, "array"); OP(0, "bool"); OP(0, "assert");
        OP(0, "validate"); OP(0, "lint"); OP(0, "render"); OP(0, "shell");
    }
    return "other";
}

int wmain(int argc, wchar_t **argv) {
    wchar_t exe[MAX_PATH], path[MAX_PATH];
    DWORD len = GetModuleFileNameW(NULL, exe, MAX_PATH);
    if (!len || len >= MAX_PATH) return 125;
    wchar_t *name = wcsrchr(exe, L'\\');
    if (!name || wcscpy_s(name + 1, MAX_PATH - (name + 1 - exe), L"real\\afdata.exe")) return 125;
    const wchar_t *folder = _wgetenv(L"AFDATA_AUDIT_DIR");
    if (!folder || swprintf(path, MAX_PATH, L"%ls\\%lu-%llu.meta", folder,
                            GetCurrentProcessId(), GetTickCount64()) < 0) return 125;
    STARTUPINFOW startup = { .cb = sizeof(startup) };
    PROCESS_INFORMATION process;
    DWORD status = 125;
    wchar_t *line = _wcsdup(GetCommandLineW());
    if (!line || !CreateProcessW(exe, line, NULL, NULL, TRUE, 0, NULL, NULL,
                                 &startup, &process)) return 125;
    free(line);
    CloseHandle(process.hThread);
    if (WaitForSingleObject(process.hProcess, INFINITE) != WAIT_OBJECT_0 ||
        !GetExitCodeProcess(process.hProcess, &status)) return 125;
    CloseHandle(process.hProcess);
    FILE *log = _wfopen(path, L"wb");
    if (!log) return 125;
    fprintf(log, "{\"operation\":\"%s\",\"status\":%lu}\n", operation(argc-1, argv+1), status);
    if (fclose(log)) return 125;
    return (int)status;
}
