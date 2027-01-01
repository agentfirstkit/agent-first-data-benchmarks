"""Shared shell experiment conditions. Safe to import on the sampling host."""

NATIVE_LANG = "en_US.UTF-8"

UNIX_ARMS = ("unix", "unix_optional")
# These additional conditions are available only in the interactive pilot.
# The default pair and the historical fixed-feedback campaign stay unchanged.
POLICY_ARMS = ("unix_required", "unix_deny", "unix_guided")
GUARDED_SKILL_ARMS = ("skill_guarded", "skill_inventory", "skill_prompt", "skill_example")
PORTABLE_ARMS = ("portable_unix", "portable_afdata")
REQUESTED = "portable_requested"
STUDY_ARMS = (*PORTABLE_ARMS, REQUESTED)
DISCOVERY_ARMS = ("path_only", "skill_current", "skill_specific", *GUARDED_SKILL_ARMS,
                  *STUDY_ARMS)
PI_ARMS = (*UNIX_ARMS, *POLICY_ARMS, *DISCOVERY_ARMS)
DEFAULT_ARMS = (*UNIX_ARMS, "afdata_only")
BASH_ARMS = (*DEFAULT_ARMS, *POLICY_ARMS, *DISCOVERY_ARMS)
LEGACY_ARMS = ("guide", "optional", "required", "minimal", "hybrid")
ARMS = (*DEFAULT_ARMS, *LEGACY_ARMS)
BASELINES = ("unix", "guide", "portable_unix")
RESTRICTED = ("afdata_only", "minimal", "hybrid")

# Use the intersection of the two base images. Never inherit the system
# search path, even if one of these programs is missing.
UNIX_TOOLS = (
    "awk", "basename", "cat", "chmod", "cmp", "comm", "cp", "cut", "date",
    "diff", "dirname", "expr", "find", "grep", "head", "iconv", "ls", "mkdir",
    "mktemp", "mv", "od", "paste", "rm", "rmdir", "sed", "sort", "tail",
    "tee", "touch", "tr", "uniq", "wc", "xargs",
)

# Alternatives point to help. They never translate a command or inspect its arguments.
TOOL_HELP = {
    "awk": ("read", "query", "set", "edit", "text replace"),
    "sed": ("text replace", "set", "edit"),
    "grep": ("text find", "read"),
    "find": ("file list",),
    "sort": ("query",),
    "uniq": ("query",),
    "cp": ("file copy",),
}


def interceptions(arm):
    if arm not in ("unix_deny", "unix_guided"):
        return {}
    return {name: [f"afdata {op} --help" for op in operations] if arm == "unix_guided" else []
            for name, operations in TOOL_HELP.items()}


def attempt_limit(arm):
    return 10 if arm in DEFAULT_ARMS else 3
