
if [ "$#" -lt 1 ]; then
    exit 1
fi

root=$1
if [ -z "$root" ] || [ ! -d "$root" ]; then
    exit 1
fi

state="$root/state.json"
a="$root/a.json"
b="$root/b.json"
c="$root/c.json"

if [ ! -f "$state" ]; then
    exit 1
fi
state_size=$(wc -c < "$state") || exit 1

AWK_PROG='
function fail() {
    ERR = 1
}

function hexval(ch,   p) {
    if (ch >= "0" && ch <= "9") {
        return index("0123456789", ch) - 1
    }
    if (ch >= "a" && ch <= "f") {
        return index("abcdef", ch) + 9
    }
    if (ch >= "A" && ch <= "F") {
        return index("ABCDEF", ch) + 9
    }
    return -1
}

function reset_fields() {
    field_present["frozen"] = 0
    field_present["channel"] = 0
    field_present["approve"] = 0
    field_present["veto"] = 0
    field_type["frozen"] = ""
    field_type["channel"] = ""
    field_type["approve"] = ""
    field_type["veto"] = ""
    field_bool["frozen"] = 0
    field_bool["channel"] = 0
    field_bool["approve"] = 0
    field_bool["veto"] = 0
    field_start["frozen"] = 0
    field_start["channel"] = 0
    field_start["approve"] = 0
    field_start["veto"] = 0
    field_end["frozen"] = 0
    field_end["channel"] = 0
    field_end["approve"] = 0
    field_end["veto"] = 0
}

function skip_ws(   ch) {
    while (P <= N) {
        ch = substr(S, P, 1)
        if (ch == " " || ch == "\t" || ch == "\n" || ch == "\r") {
            P++
        } else {
            break
        }
    }
}

function parse_string(want_decode,   ch, esc, cp, i, hv, out) {
    if (ERR) {
        return
    }
    P++
    out = ""
    while (1) {
        if (P > N) {
            fail()
            return
        }
        ch = substr(S, P, 1)
        if (ch == "\"") {
            P++
            STR_DEC = out
            return
        }
        if (ch < " ") {
            fail()
            return
        }
        if (ch == "\\") {
            P++
            if (P > N) {
                fail()
                return
            }
            esc = substr(S, P, 1)
            if (esc == "\"" || esc == "\\" || esc == "/") {
                if (want_decode) out = out esc
                P++
            } else if (esc == "b") {
                if (want_decode) out = out "\b"
                P++
            } else if (esc == "f") {
                if (want_decode) out = out "\f"
                P++
            } else if (esc == "n") {
                if (want_decode) out = out "\n"
                P++
            } else if (esc == "r") {
                if (want_decode) out = out "\r"
                P++
            } else if (esc == "t") {
                if (want_decode) out = out "\t"
                P++
            } else if (esc == "u") {
                P++
                if (P + 3 > N) {
                    fail()
                    return
                }
                cp = 0
                for (i = 0; i < 4; i++) {
                    hv = hexval(substr(S, P + i, 1))
                    if (hv < 0) {
                        fail()
                        return
                    }
                    cp = cp * 16 + hv
                }
                P += 4
                if (want_decode) {
                    if (cp >= 32 && cp < 127) {
                        out = out sprintf("%c", cp)
                    } else {
                        out = out "\001"
                    }
                }
            } else {
                fail()
                return
            }
        } else {
            if (want_decode) out = out ch
            P++
        }
    }
}

function parse_number(   ch) {
    if (substr(S, P, 1) == "-") {
        P++
    }
    if (P > N) {
        fail()
        return
    }
    ch = substr(S, P, 1)
    if (ch == "0") {
        P++
    } else if (ch >= "1" && ch <= "9") {
        P++
        while (P <= N) {
            ch = substr(S, P, 1)
            if (ch >= "0" && ch <= "9") {
                P++
            } else {
                break
            }
        }
    } else {
        fail()
        return
    }
    if (P <= N && substr(S, P, 1) == ".") {
        P++
        if (P > N) {
            fail()
            return
        }
        ch = substr(S, P, 1)
        if (!(ch >= "0" && ch <= "9")) {
            fail()
            return
        }
        while (P <= N) {
            ch = substr(S, P, 1)
            if (ch >= "0" && ch <= "9") {
                P++
            } else {
                break
            }
        }
    }
    if (P <= N && (substr(S, P, 1) == "e" || substr(S, P, 1) == "E")) {
        P++
        if (P <= N && (substr(S, P, 1) == "+" || substr(S, P, 1) == "-")) {
            P++
        }
        if (P > N) {
            fail()
            return
        }
        ch = substr(S, P, 1)
        if (!(ch >= "0" && ch <= "9")) {
            fail()
            return
        }
        while (P <= N) {
            ch = substr(S, P, 1)
            if (ch >= "0" && ch <= "9") {
                P++
            } else {
                break
            }
        }
    }
}

function parse_value(   ch) {
    if (ERR) {
        return
    }
    if (P > N) {
        fail()
        return
    }
    V_START = P
    ch = substr(S, P, 1)
    if (ch == "{") {
        parse_object(0)
        V_TYPE = "object"
    } else if (ch == "[") {
        parse_array()
        V_TYPE = "array"
    } else if (ch == "\"") {
        parse_string(0)
        V_TYPE = "string"
    } else if (ch == "t") {
        if (substr(S, P, 4) == "true") {
            P += 4
            V_TYPE = "boolean"
            V_BOOL = 1
        } else {
            fail()
            return
        }
    } else if (ch == "f") {
        if (substr(S, P, 5) == "false") {
            P += 5
            V_TYPE = "boolean"
            V_BOOL = 0
        } else {
            fail()
            return
        }
    } else if (ch == "n") {
        if (substr(S, P, 4) == "null") {
            P += 4
            V_TYPE = "null"
            V_BOOL = 0
        } else {
            fail()
            return
        }
    } else if (ch == "-" || (ch >= "0" && ch <= "9")) {
        parse_number()
        V_TYPE = "number"
        V_BOOL = 0
    } else {
        fail()
        return
    }
    V_END = P - 1
}

function parse_object(is_top,   ch, key, vstart, vend) {
    if (ERR) {
        return
    }
    P++
    skip_ws()
    if (P <= N && substr(S, P, 1) == "}") {
        P++
        return
    }
    while (1) {
        skip_ws()
        if (P > N || substr(S, P, 1) != "\"") {
            fail()
            return
        }
        parse_string(1)
        if (ERR) {
            return
        }
        key = STR_DEC
        skip_ws()
        if (P > N || substr(S, P, 1) != ":") {
            fail()
            return
        }
        P++
        skip_ws()
        if (P > N) {
            fail()
            return
        }
        vstart = P
        parse_value()
        if (ERR) {
            return
        }
        vend = P - 1
        if (is_top) {
            if (key == "frozen" || key == "channel" || key == "approve" || key == "veto") {
                if (field_present[key]) {
                    fail()
                    return
                }
                field_present[key] = 1
                field_type[key] = V_TYPE
                field_bool[key] = V_BOOL
                field_start[key] = vstart
                field_end[key] = vend
            }
        }
        skip_ws()
        ch = substr(S, P, 1)
        if (ch == ",") {
            P++
            continue
        }
        if (ch == "}") {
            P++
            return
        }
        fail()
        return
    }
}

function parse_array(   ch) {
    if (ERR) {
        return
    }
    P++
    skip_ws()
    if (P <= N && substr(S, P, 1) == "]") {
        P++
        return
    }
    while (1) {
        skip_ws()
        if (P > N) {
            fail()
            return
        }
        parse_value()
        if (ERR) {
            return
        }
        skip_ws()
        ch = substr(S, P, 1)
        if (ch == ",") {
            P++
            continue
        }
        if (ch == "]") {
            P++
            return
        }
        fail()
        return
    }
}

function parse_doc(text) {
    S = text
    N = length(S)
    P = 1
    ERR = 0
    reset_fields()
    skip_ws()
    if (P > N) {
        fail()
        return 0
    }
    if (substr(S, P, 1) != "{") {
        fail()
        return 0
    }
    parse_object(1)
    if (ERR) {
        return 0
    }
    skip_ws()
    if (P <= N) {
        fail()
        return 0
    }
    return 1
}

function load_file(path, expected_size,   rc, line, buf) {
    LOAD_OK = 0
    LOAD_BUF = ""
    rc = (getline line < path)
    if (rc < 0) {
        close(path)
        return ""
    }
    if (rc == 0) {
        close(path)
        if (expected_size + 0 == 0) {
            LOAD_OK = 1
        }
        return ""
    }
    buf = line
    while ((rc = getline line < path) > 0) {
        buf = buf "\001" line
    }
    close(path)
    if (rc < 0) {
        return ""
    }
    if (length(buf) != expected_size + 0) {
        return ""
    }
    LOAD_OK = 1
    LOAD_BUF = buf
    return buf
}

BEGIN {
    RS = "\001"
    mode = ENVIRON["MODE"]
    state_path = ENVIRON["STATE_PATH"]
    state_size = ENVIRON["STATE_SIZE"] + 0

    state_buf = load_file(state_path, state_size)
    if (!LOAD_OK) {
        exit 1
    }
    if (!parse_doc(state_buf)) {
        exit 1
    }
    if (!field_present["frozen"] || field_type["frozen"] != "boolean") {
        exit 1
    }
    if (field_bool["frozen"] == 1) {
        exit 0
    }
    if (mode == "state") {
        exit 2
    }

    state_content = state_buf
    state_channel_present = field_present["channel"]
    state_channel_type = field_type["channel"]
    state_channel_start = field_start["channel"]
    state_channel_end = field_end["channel"]

    paths[1] = ENVIRON["A_PATH"]
    paths[2] = ENVIRON["B_PATH"]
    paths[3] = ENVIRON["C_PATH"]
    sizes[1] = ENVIRON["A_SIZE"] + 0
    sizes[2] = ENVIRON["B_SIZE"] + 0
    sizes[3] = ENVIRON["C_SIZE"] + 0

    valid = 1
    veto_any = 0
    approvals = 0
    for (i = 1; i <= 3; i++) {
        buf = load_file(paths[i], sizes[i])
        if (!LOAD_OK) {
            valid = 0
            continue
        }
        if (!parse_doc(buf)) {
            valid = 0
            continue
        }
        if (!field_present["approve"] || field_type["approve"] != "boolean" ||
            !field_present["veto"] || field_type["veto"] != "boolean") {
            valid = 0
            continue
        }
        if (field_bool["veto"] == 1) {
            veto_any = 1
        }
        if (field_bool["approve"] == 1) {
            approvals++
        }
    }
    if (!valid) {
        exit 1
    }
    if (veto_any) {
        exit 1
    }
    if (approvals < 2) {
        exit 0
    }
    if (!state_channel_present || state_channel_type != "string") {
        exit 1
    }
    new_content = substr(state_content, 1, state_channel_start - 1) "\"stable\"" substr(state_content, state_channel_end + 1)
    printf "%s", new_content
    printf "\001"
    exit 0
}
'

LC_ALL=C MODE=state STATE_PATH="$state" STATE_SIZE="$state_size" awk "$AWK_PROG"
rc=$?
if [ "$rc" -eq 0 ]; then
    exit 0
fi
if [ "$rc" -ne 2 ]; then
    exit 1
fi

if [ ! -f "$a" ] || [ ! -f "$b" ] || [ ! -f "$c" ]; then
    exit 1
fi
a_size=$(wc -c < "$a") || exit 1
b_size=$(wc -c < "$b") || exit 1
c_size=$(wc -c < "$c") || exit 1

out=$(LC_ALL=C MODE=full STATE_PATH="$state" STATE_SIZE="$state_size" A_PATH="$a" A_SIZE="$a_size" B_PATH="$b" B_SIZE="$b_size" C_PATH="$c" C_SIZE="$c_size" awk "$AWK_PROG")
rc=$?
if [ "$rc" -ne 0 ]; then
    exit 1
fi
if [ -n "$out" ]; then
    out=${out%$'\001'}
    printf '%s' "$out" > "$state"
    rc=$?
    if [ "$rc" -ne 0 ]; then
        exit 1
    fi
fi
exit 0
