# ~/.bashrc

# Exit early for non-interactive shells
[[ $- != *i* ]] && return

# History
# Exported: a child bash without this file (--norc, --rcfile) would cut the history file to 500 lines.
export HISTSIZE=1000000
export HISTFILESIZE=2000000
# Keep credentials out of the (huge) history file; a leading space also skips a line.
# HISTIGNORE is colon-separated and can't escape a colon, so `?` stands in for one.
HISTCONTROL=ignoreboth
HISTIGNORE='*Bearer *:*TOKEN=*:*PASSWORD=*:*SECRET=*:*_KEY=*:*sk-ant-*:*mongodb*?//*@*:*ghp_*:*github_pat_*:*_authToken*'
# Without it every exiting shell overwrites the file with its own list, losing other panes' commands.
shopt -s histappend

sync="${SYNC_DIR:-"$HOME/syncthing"}"
s="$sync"

# Terminal
export TERM=xterm-256color

# SSH logins get no runtime folder, and a tmux started there passes the gap on: GTK apps then mount ~/.gvfs.
[[ -z $XDG_RUNTIME_DIR && -O /run/user/$UID ]] && export XDG_RUNTIME_DIR=/run/user/$UID

# Load secrets as variables of this shell only: no command started from it inherits them.
if [ -f "$HOME/.config/secrets/env" ]; then
    source "$HOME/.config/secrets/env"
    while read -r _n; do export -n "$_n"; done < <(sed -nE 's/^[[:space:]]*export[[:space:]]+([A-Za-z_][A-Za-z0-9_]*)=.*/\1/p' "$HOME/.config/secrets/env")
    unset _n
fi

# _secret NAME: one value from ~/.config/secrets/env, read when a function needs it, so a changed file counts at once.
# The subshell keeps the rest of the file out of this shell; the shell's own variable answers when the file lacks it.
# Interactive shells only: an agent's tool shell has this function too and must not print a value.
_secret() (
    [[ $- == *i* ]] || { echo '_secret: interactive shells only' >&2; exit 3; }
    [[ ${1:-} =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || exit 2
    # shellcheck source=/dev/null
    [ -r "$HOME/.config/secrets/env" ] && . "$HOME/.config/secrets/env" >/dev/null 2>&1
    printf '%s' "${!1:-}"
)

# Android has no /etc/hostname, so the phone keeps mood's machine name in the secrets file.
mood() { MOOD_HOST=$(_secret MOOD_HOST) command mood "$@"; }

### System utilities

# Void-only; elsewhere (the phone) `install` stays coreutils' and `update` the local script.
if command -v xbps-install >/dev/null 2>&1; then
    install() {
        [[ $- == *i* ]] || {
            command install "$@"
            return
        }
        sudo xbps-install -S "$@"
    }

    remove() {
        sudo xbps-remove -R "$@"
    }

    removeoldkernels() {
        sudo vkpurge rm all
    }
fi

update() {
    if command -v xbps-install >/dev/null 2>&1; then
        sudo xbps-install -Syu || true
        # cdrtools' install script gives these root capabilities back on every update.
        for f in /usr/bin/cdrecord /usr/bin/cdda2wav /usr/bin/readcd; do
            [ -n "$(getcap "$f" 2>/dev/null)" ] && sudo setcap -r "$f"
        done
        # Polkit lets only the local desktop session update system flatpaks without a password; over ssh it refuses.
        if command -v flatpak >/dev/null 2>&1; then
            sudo flatpak update -y --system || true
            # Flatpak picks the GL extension of the loaded NVIDIA driver; fetch the new driver's now, or apps started at the next login draw blank.
            local nv
            nv=$(xbps-query -p pkgver nvidia 2>/dev/null); nv=${nv#nvidia-}; nv=${nv%_*}
            if [ -n "$nv" ] && ! flatpak info --system "org.freedesktop.Platform.GL.nvidia-${nv//./-}" >/dev/null 2>&1; then
                sudo flatpak install -y --system flathub "org.freedesktop.Platform.GL.nvidia-${nv//./-}" || true
            fi
        fi
        # End sudo's ticket: every step below runs third-party build and install scripts in this terminal.
        sudo -k
        # A new ibus needs its patched XIM server rebuilt (no-op when it is current).
        command -v ibus-x11-build >/dev/null 2>&1 && { ibus-x11-build || true; }
        # A new xfce4-panel needs its synced tasklist plugin rebuilt (no-op when it is current).
        command -v xfce4-tasklist-build >/dev/null 2>&1 && { xfce4-tasklist-build || true; }
    elif type -P update >/dev/null; then
        command update || true
    fi

    command -v rustup >/dev/null 2>&1 && rustup update || true

    # nvm's default Node would fall behind the system one: move it to the newest 24.x, carry the globals over.
    if type nvm >/dev/null 2>&1; then
        local old
        old=$(nvm version default)
        # A full version, not "24": services read the alias file as a path component.
        nvm install 24 >/dev/null && nvm alias default "$(nvm version 24)" >/dev/null
        [ "$old" = "$(nvm version default)" ] || nvm reinstall-packages "$old"
        npm update -g || true
    fi
    # npm MCP servers start from ~/.local; only this refreshes them, never an agent start.
    command -v agent-parity >/dev/null 2>&1 && { agent-parity mcp install || true; }
    command -v uv >/dev/null 2>&1 && { uv self update || true; uv tool upgrade --all || true; }
    command -v pipx >/dev/null 2>&1 && pipx upgrade-all || true
    # bun upgrade hits api.github.com; use gh's token when logged in so anonymous rate limits do not fail it.
    if command -v bun >/dev/null 2>&1; then
        local gh_tok="${GITHUB_TOKEN:-}"
        if [ -z "$gh_tok" ] && command -v gh >/dev/null 2>&1; then
            gh_tok=$(gh auth token 2>/dev/null || true)
        fi
        if [ -n "$gh_tok" ]; then
            GITHUB_TOKEN="$gh_tok" bun upgrade || true
        else
            bun upgrade || true
        fi
    fi
    # webshot's browser: Playwright's headless Chromium; webshot takes the newest build it finds.
    # Only a release that has been out for a week runs, so a hijacked one has time to be pulled.
    if [ -d "$HOME/.cache/ms-playwright" ] && command -v npx >/dev/null 2>&1; then
        npx -y --min-release-age=7 playwright@latest install --only-shell chromium || true
    fi

    # Agent CLIs with their own updater; Codex and Vibe came with npm and uv above.
    local b
    for b in claude copilot cursor-agent agy; do
        if command -v "$b" >/dev/null 2>&1; then "$b" update || true; fi
    done

    command -v flatpak >/dev/null 2>&1 && { flatpak update -y --user || true; }

    # Apps from GitHub releases or own forks that no package manager covers; each does nothing when current.
    for b in rustdesk-update obsidian-update localsend-update flameshot-update xfce4-notes-update millennium-update odysseus-update; do
        if command -v "$b" >/dev/null 2>&1; then "$b" || true; fi
    done
}

mvp() {
    rsync -ah --progress "$@"
}

mvpr() {
    rsync -ah --progress --remove-source-files "$@"
}

# yt-dlp shortcuts. Files land in the XDG download dir (override with YT_DIR).
#   yt <url> [args]   best video+audio, merged to mp4
#   yt a   <url>      audio only -> mp3
#   yt t   <url>      thumbnail only
#   yt sub <url>      video with embedded subtitles
yt() {
    # The phone has its own `yt {vid|mp3|png} URL` script; hand those through to it.
    case "${1:-}" in vid | mp3 | png) if type -P yt >/dev/null; then command yt "$@"; return; fi ;; esac
    local out="${YT_DIR:-$(xdg-user-dir DOWNLOAD 2>/dev/null || printf '%s' "$HOME/downloads")}"
    case "${1:-}" in
        a | audio)
            shift
            yt-dlp -x --audio-format mp3 -P "$out" "$@"
            ;;
        t | thumb)
            shift
            yt-dlp --skip-download --write-thumbnail -P "$out" "$@"
            ;;
        sub)
            shift
            yt-dlp --embed-subs --sub-langs all -P "$out" "$@"
            ;;
        '')
            printf 'Usage: yt <url> | yt a <url> | yt t <url> | yt sub <url>\n' >&2
            return 2
            ;;
        *) yt-dlp -f 'bv*+ba/b' --merge-output-format mp4 -P "$out" "$@" ;;
    esac
}

reloadcaddy() {
    sudo caddy fmt --overwrite /etc/caddy/Caddyfile \
        && sudo -u caddy caddy validate --config /etc/caddy/Caddyfile \
        && sudo caddy reload --config /etc/caddy/Caddyfile
}

copy() {
    if [ $# -eq 0 ] && [ ! -t 0 ]; then
        xclip -selection clipboard -in
        return $?
    fi

    if [ $# -gt 0 ]; then
        case "${1,,}" in
            *.png) xclip -selection clipboard -t image/png -in "$1" ;;
            *.jpg | *.jpeg) xclip -selection clipboard -t image/jpeg -in "$1" ;;
            *.webp) xclip -selection clipboard -t image/webp -in "$1" ;;
            *) cat "$@" | xclip -selection clipboard -in ;;
        esac
        return $?
    fi

    echo "Usage:"
    echo "  command | copy"
    echo "  copy file1 [file2 ...]"
    return 1
}

imgtxt() {
    local targets type tmp rc

    targets=$(xclip -selection clipboard -t TARGETS -o 2>/dev/null)
    type=$(grep -m1 -x 'image/png' <<<"$targets" || grep -m1 '^image/' <<<"$targets") || {
        echo "No image found in the clipboard." >&2
        return 1
    }

    tmp=$(mktemp --suffix=.png)
    xclip -selection clipboard -t "$type" -o | magick - "$tmp"

    if [[ $(magick "$tmp" -colorspace Gray -format '%[fx:mean < 0.4]' info:) == 1 ]]; then
        magick "$tmp" -colorspace Gray -negate -resize 200% "$tmp"
    fi

    tesseract-ocr "$tmp" stdout 2>/dev/null
    rc=$?
    rm -f "$tmp"
    return $rc
}

cpimgtxt() {
    local text
    text=$(imgtxt) || return

    if [[ $text != *[![:space:]]* ]]; then
        echo "No text found in the image." >&2
        return 1
    fi

    printf '%s\n' "$text"
    printf '%s' "$text" | copy
}

hash() {
    [[ $1 == -* || $- != *i* ]] && {
        builtin hash "$@"
        return
    }

    local alg="sha256"

    usage() {
        echo "Usage:"
        echo "  hash [algorithm] <file>"
        echo "  hash [algorithm] <text...>"
        echo
        echo "Available:"
        echo "  md5 sha1 sha224 sha256 sha384 sha512 b2"
    }

    [[ $# -eq 0 ]] && {
        usage
        return 1
    }

    case "$1" in
        md5 | sha1 | sha224 | sha256 | sha384 | sha512 | b2)
            alg="$1"
            shift
            ;;
    esac

    [[ $# -eq 0 ]] && {
        usage
        return 1
    }

    local cmd
    case "$alg" in
        b2) cmd=b2sum ;;
        *) cmd="${alg}sum" ;;
    esac

    if [[ $# -eq 1 && -f "$1" ]]; then
        "$cmd" -- "$1"
    else
        printf '%s' "$*" | "$cmd"
    fi
}

topdf() {
    if [ $# -eq 0 ]; then
        echo "Usage: topdf file.odt [file2.odt ...]"
        return 1
    fi

    for file in "$@"; do
        if [ ! -f "$file" ]; then
            echo "File not found: $file"
            continue
        fi

        soffice --headless --nologo --nofirststartwizard --convert-to pdf "$file"
    done
}

rmexif() {
    if [[ $# -eq 0 ]]; then
        echo "Usage: rmexif <file(s)>"
        return 1
    fi

    exiftool -all= -overwrite_original "$@"
}

_kebab_case() {
    local name="$1" keep_ext="${2:-0}"
    local leading ext stem last prev

    leading="${name%%[!.]*}"
    name="${name#"$leading"}"

    stem="$name"
    ext=""

    if [[ $keep_ext -ne 0 && "$name" == ?*.* ]]; then
        last="${name##*.}"
        if [[ "$last" =~ ^[A-Za-z0-9]{1,8}$ ]]; then
            ext=".${last}"
            stem="${name%.*}"
            prev="${stem##*.}"
            if [[ "$stem" == ?*.* && "${prev,,}" == "tar" ]]; then
                ext=".${prev}${ext}"
                stem="${stem%.*}"
            fi
        fi
    fi

    stem=$(printf '%s' "$stem" | sed -E '
        :d
        s#(^|[^0-9._])([0-9]{1,3})[._]([0-9]{1,3})([^0-9]|$)#\1\2/\3\4#
        td
        s#([a-z0-9])([A-Z])#\1-\2#g
        s#([A-Z]+)([A-Z][a-z])#\1-\2#g
        s#([A-Za-z])([0-9])#\1-\2#g
        s#([0-9])([A-Za-z])#\1-\2#g
        s#[^[:alnum:]/]+#-#g
        s#-+#-#g
        s#^-##
        s#-$##
    ')

    stem="${stem,,}"
    printf '%s%s%s' "$leading" "${stem//\//.}" "${ext,,}"
}

kebabify() {
    local recursive=0 dry=0

    usage() {
        cat <<'EOF'
Usage: kebabify [-r] [-n] [path...]

Renames files and directories to kebab-case. With no paths, every non-hidden
entry in the current directory is renamed.

  -r, --recursive  descend into subdirectories, renaming deepest names first
  -n, --dry-run    print the renames without performing them
EOF
    }

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --recursive) recursive=1 ;;
            --dry-run) dry=1 ;;
            --help)
                usage
                return 0
                ;;
            --)
                shift
                break
                ;;
            -?*)
                local flags="${1#-}" i flag
                for ((i = 0; i < ${#flags}; i++)); do
                    flag="${flags:i:1}"
                    case "$flag" in
                        r) recursive=1 ;;
                        n) dry=1 ;;
                        h)
                            usage
                            return 0
                            ;;
                        *)
                            printf 'kebabify: unknown option: -%s\n' "$flag" >&2
                            return 2
                            ;;
                    esac
                done
                ;;
            *) break ;;
        esac
        shift
    done

    local -a queue=()
    if [[ $# -gt 0 ]]; then
        # Tab completion leaves a trailing slash, which would make the name empty.
        queue=("${@%/}")
    else
        local entry
        for entry in *; do
            [[ -e "$entry" || -L "$entry" ]] && queue+=("$entry")
        done
    fi

    local -a targets=()
    local path sub
    for path in "${queue[@]}"; do
        if [[ $recursive -eq 1 && -d "$path" && ! -L "$path" ]]; then
            # Relative to $path, so a hidden directory above it doesn't hide everything below.
            while IFS= read -r -d '' sub; do
                targets+=("$path/${sub#./}")
            done < <(builtin cd -- "$path" && find . -mindepth 1 -depth -not -path '*/.*' -print0)
        fi
        targets+=("$path")
    done

    local -A planned=()
    local dir base new target
    for path in "${targets[@]}"; do
        [[ -e "$path" || -L "$path" ]] || continue

        base="${path##*/}"
        dir="${path%/*}"
        [[ "$dir" == "$path" ]] && dir="."

        if [[ -d "$path" && ! -L "$path" ]]; then
            new=$(_kebab_case "$base")
        else
            new=$(_kebab_case "$base" 1)
        fi

        [[ -z "$new" || "$new" == "$base" ]] && continue

        target="$dir/$new"
        if [[ -e "$target" || -L "$target" || -n "${planned[$target]:-}" ]]; then
            printf 'SKIP: "%s" -> "%s" (target already exists)\n' "$path" "$new"
            continue
        fi
        planned["$target"]=1

        printf 'RENAME: "%s" -> "%s"\n' "$path" "$new"
        [[ $dry -eq 1 ]] || mv -- "$path" "$target"
    done
}

compress() {
    local algo="$1"
    shift || true

    local use_password=0

    usage() {
        cat <<'EOF'
Usage:
  compress <xz|gz|gzip|zstd|bz2|bzip2|lz4|zip|rar|7z> [pass] <files-or-folders...>

Examples:
  compress xz folder
  compress zstd photos/
  compress zip pass folder
  compress rar pass folder
  compress 7z pass folder
EOF
    }

    if [[ -z "$algo" || "$algo" == "-h" || "$algo" == "--help" ]]; then
        usage
        return 1
    fi

    if [[ "${1:-}" == "pass" ]]; then
        use_password=1
        shift
    fi

    if [[ $# -eq 0 ]]; then
        usage
        return 1
    fi

    local out tmp

    case "$algo" in
        xz | best)
            if [[ $use_password -eq 1 ]]; then
                echo "Password protection is not supported for xz archives."
                return 1
            fi
            out="archive.tar.xz"
            tmp="${out}.tmp"
            tar --exclude="$out" --exclude="$tmp" -cvf "$tmp" -I 'xz -9e --threads=0' "$@" && mv -f "$tmp" "$out" || {
                rm -f "$tmp"
                return 1
            }
            ;;

        gz | gzip)
            if [[ $use_password -eq 1 ]]; then
                echo "Password protection is not supported for gzip archives."
                return 1
            fi
            out="archive.tar.gz"
            tmp="${out}.tmp"
            tar --exclude="$out" --exclude="$tmp" -cvf "$tmp" -I 'gzip -9' "$@" && mv -f "$tmp" "$out" || {
                rm -f "$tmp"
                return 1
            }
            ;;

        zstd)
            if [[ $use_password -eq 1 ]]; then
                echo "Password protection is not supported for zstd archives."
                return 1
            fi
            out="archive.tar.zst"
            tmp="${out}.tmp"
            tar --exclude="$out" --exclude="$tmp" -cvf "$tmp" -I 'zstd -19 -T0' "$@" && mv -f "$tmp" "$out" || {
                rm -f "$tmp"
                return 1
            }
            ;;

        bz2 | bzip2)
            if [[ $use_password -eq 1 ]]; then
                echo "Password protection is not supported for bzip2 archives."
                return 1
            fi
            out="archive.tar.bz2"
            tmp="${out}.tmp"
            tar --exclude="$out" --exclude="$tmp" -cvf "$tmp" -I 'bzip2 -9' "$@" && mv -f "$tmp" "$out" || {
                rm -f "$tmp"
                return 1
            }
            ;;

        lz4)
            if [[ $use_password -eq 1 ]]; then
                echo "Password protection is not supported for lz4 archives."
                return 1
            fi
            out="archive.tar.lz4"
            tmp="${out}.tmp"
            tar --exclude="$out" --exclude="$tmp" -cvf "$tmp" -I 'lz4 -9' "$@" && mv -f "$tmp" "$out" || {
                rm -f "$tmp"
                return 1
            }
            ;;

        zip)
            out="archive.zip"
            # zip, rar and 7z add to an existing archive instead of replacing it.
            rm -f "$out"
            if [[ $use_password -eq 1 ]]; then
                zip -e -r "$out" "$@"
            else
                zip -r "$out" "$@"
            fi
            ;;

        rar)
            out="archive.rar"
            rm -f "$out"
            if [[ $use_password -eq 1 ]]; then
                rar a -hp "$out" "$@"
            else
                rar a "$out" "$@"
            fi
            ;;

        7z)
            out="archive.7z"
            rm -f "$out"
            if [[ $use_password -eq 1 ]]; then
                7z a -t7z -mx=9 -mhe=on -p "$out" "$@"
            else
                7z a -t7z -mx=9 "$out" "$@"
            fi
            ;;

        *)
            echo "Unknown compression: $algo"
            usage
            return 1
            ;;
    esac
}

# Re-render width-bound pagers (bat, glow, man) on SIGWINCH while keeping less open at the same line.
_reflow_pager() {
    local mode="$1" auto_quit="$2" code
    shift 2
    IFS= read -r -d '' code <<'PYEOF' || true
import fcntl, os, pty, re, select, shutil, signal, struct, subprocess, sys, tempfile, termios, time

ANSI_RE = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|.\x08")
BAT_LINE_RE = re.compile(r"^\s*(\d+)\s*│")
BAT_CONT_RE = re.compile(r"^\s+│")


def strip_ansi(s):
    return ANSI_RE.sub("", s)


def get_winsize(fd):
    try:
        rows, cols, _, _ = struct.unpack("HHHH", fcntl.ioctl(fd, termios.TIOCGWINSZ, b"\0" * 8))
        if rows > 0 and cols > 0:
            return rows, cols
    except OSError:
        pass
    return 24, 80


def set_winsize(fd, rows, cols):
    try:
        fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
    except OSError:
        pass


def render(mode, cols, args, stdin_path, is_mandoc):
    env = None
    if mode == "bat":
        cmd = ["bat", "--color=always", "--decorations=always", "--paging=never", f"--terminal-width={cols}", *args]
    elif mode == "glow":
        has_style = any(a in ("-s", "--style") or a.startswith("--style=") for a in args)
        cmd = ["glow", *([] if has_style else ["-s", "dark"]), "-w", str(cols), *args]
    elif mode == "man":
        env = os.environ.copy()
        env["MANPAGER"] = "cat"
        env["PAGER"] = "cat"
        env["MANWIDTH"] = str(cols)
        cmd = ["man", "-O", f"width={cols}", *args] if is_mandoc else ["man", *args]
    else:
        raise ValueError(mode)
    if stdin_path is not None:
        with open(stdin_path, "rb") as sf:
            p = subprocess.run(cmd, stdin=sf, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
    else:
        p = subprocess.run(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
    return p.returncode, p.stdout, p.stderr


def find_target_line(old_lines, new_lines, old_top):
    if old_top <= 1 or not old_lines or not new_lines:
        return 1
    idx = min(max(old_top - 1, 0), len(old_lines) - 1)
    est = round((old_top - 1) * len(new_lines) / max(1, len(old_lines)))
    src_num = None
    for j in range(idx, max(-1, idx - 25), -1):
        plain = strip_ansi(old_lines[j])
        m = BAT_LINE_RE.match(plain)
        if m:
            src_num = m.group(1)
            break
        if not BAT_CONT_RE.match(plain):
            break
    if src_num is not None:
        pat = re.compile(rf"^\s*{src_num}\s*│")
        hits = [i for i, line in enumerate(new_lines) if pat.match(strip_ansi(line))]
        if hits:
            return min(hits, key=lambda i: abs(i - est)) + 1
    anchor = ""
    for j in range(idx, min(len(old_lines), idx + 5)):
        words = strip_ansi(old_lines[j]).split()
        if len(words) >= 2:
            anchor = " ".join(words[:3])
            break
    if anchor:
        lo, hi = max(0, est - 80), min(len(new_lines), est + 80)
        hits = [i for i in range(lo, hi) if anchor in " ".join(strip_ansi(new_lines[i]).split())]
        if hits:
            return min(hits, key=lambda i: abs(i - est)) + 1
    return max(1, min(len(new_lines), est + 1))


def main():
    mode, auto_quit, args = sys.argv[1], sys.argv[2] == "1", sys.argv[3:]
    is_mandoc = False
    if mode == "man":
        is_mandoc = subprocess.run(["man", "--version"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode != 0

    td = tempfile.mkdtemp(prefix="reflow-")
    stdin_path = tty_fd = saved_tcattr = child_pid = mfd = None
    own_tty = False
    child_reaped = [False]

    def on_term(_sig, _frame):
        raise SystemExit(0)

    signal.signal(signal.SIGTERM, on_term)
    signal.signal(signal.SIGHUP, on_term)

    try:
        if not sys.stdin.isatty():
            stdin_path = os.path.join(td, "in")
            with open(stdin_path, "wb") as sf:
                shutil.copyfileobj(sys.stdin.buffer, sf)
            try:
                tty_fd = os.open("/dev/tty", os.O_RDWR)
                own_tty = True
            except OSError:
                tty_fd = None
        else:
            tty_fd = sys.stdin.fileno()

        rows, cols = get_winsize(tty_fd if tty_fd is not None else sys.stdout.fileno())
        rc, out, err = render(mode, cols, args, stdin_path, is_mandoc)
        if rc != 0:
            if out:
                os.write(1, out)
            if err:
                os.write(2, err)
            sys.exit(rc)
        if not out:
            if err:
                os.write(2, err)
            sys.exit(0)
        if tty_fd is None or (auto_quit and out.count(b"\n") < rows):
            os.write(1, out)
            sys.exit(0)

        rf = os.path.join(td, "_")
        with open(rf, "wb") as f:
            f.write(out)
        cur_lines = out.decode("utf-8", "replace").splitlines()
        cur_rows, cur_cols = rows, cols
        winch_at = [0.0]
        child_stopped = [False]

        def on_winch(_sig, _frame):
            winch_at[0] = time.monotonic()

        def on_chld(_sig, _frame):
            if child_pid is None or child_reaped[0]:
                return
            try:
                p, st = os.waitpid(child_pid, os.WNOHANG | os.WUNTRACED)
                if p == child_pid:
                    if os.WIFSTOPPED(st):
                        child_stopped[0] = True
                    else:
                        child_reaped[0] = True
            except ChildProcessError:
                child_reaped[0] = True

        signal.signal(signal.SIGWINCH, on_winch)
        signal.signal(signal.SIGCHLD, on_chld)

        child_pid, mfd = pty.fork()
        if child_pid == 0:
            os.chdir(td)
            os.execvp("less", ["less", "-R", "-K", "-+F", "-Ps?e(END)::", "_"])

        set_winsize(mfd, cur_rows, cur_cols)
        saved_tcattr = termios.tcgetattr(tty_fd)
        raw = termios.tcgetattr(tty_fd)
        raw[0] &= ~(termios.IGNBRK | termios.BRKINT | termios.PARMRK | termios.ISTRIP | termios.INLCR | termios.IGNCR | termios.ICRNL | termios.IXON)
        raw[1] &= ~termios.OPOST
        raw[2] &= ~(termios.CSIZE | termios.PARENB)
        raw[2] |= termios.CS8
        raw[3] &= ~(termios.ECHO | termios.ECHONL | termios.ICANON | termios.ISIG | termios.IEXTEN)
        raw[6][termios.VMIN] = 1
        raw[6][termios.VTIME] = 0
        termios.tcsetattr(tty_fd, termios.TCSADRAIN, raw)

        def query_top_line():
            while True:
                r, _, _ = select.select([mfd], [], [], 0.01)
                if not r:
                    break
                try:
                    d = os.read(mfd, 16384)
                    if not d:
                        return 1
                    os.write(1, d)
                except OSError:
                    return 1
            os.write(mfd, b"=")
            buf = b""
            deadline = time.monotonic() + 0.25
            while time.monotonic() < deadline:
                r, _, _ = select.select([mfd], [], [], 0.04)
                if not r:
                    if buf:
                        break
                    continue
                try:
                    d = os.read(mfd, 16384)
                    if not d:
                        break
                    buf += d
                    plain = strip_ansi(buf.decode("utf-8", "replace"))
                    if "lines " in plain or "(press RETURN)" in plain or "byte " in plain:
                        r2, _, _ = select.select([mfd], [], [], 0.02)
                        if r2:
                            buf += os.read(mfd, 16384)
                        break
                except OSError:
                    break
            plain = strip_ansi(buf.decode("utf-8", "replace"))
            if "(press RETURN)" in plain:
                os.write(mfd, b"\r")
                r3, _, _ = select.select([mfd], [], [], 0.05)
                if r3:
                    try:
                        os.read(mfd, 16384)
                    except OSError:
                        pass
            m = re.search(r"lines\s+(\d+)-", plain)
            return int(m.group(1)) if m else 1

        def do_reflow(new_rows, new_cols):
            nonlocal cur_lines, cur_rows, cur_cols
            set_winsize(mfd, new_rows, new_cols)
            cur_rows, cur_cols = new_rows, new_cols
            time.sleep(0.03)
            old_top = query_top_line()
            rc2, new_out, _ = render(mode, new_cols, args, stdin_path, is_mandoc)
            if rc2 != 0 or not new_out:
                return
            new_lines = new_out.decode("utf-8", "replace").splitlines()
            tgt = find_target_line(cur_lines, new_lines, old_top)
            with open(rf, "wb") as f:
                f.write(new_out)
            cur_lines = new_lines
            os.write(mfd, f"R{tgt}g".encode())

        while True:
            if child_stopped[0]:
                child_stopped[0] = False
                termios.tcsetattr(tty_fd, termios.TCSADRAIN, saved_tcattr)
                os.kill(os.getpid(), signal.SIGSTOP)
                termios.tcsetattr(tty_fd, termios.TCSADRAIN, raw)
                try:
                    os.kill(child_pid, signal.SIGCONT)
                except OSError:
                    break
                winch_at[0] = time.monotonic()

            try:
                rlist, _, _ = select.select([tty_fd, mfd], [], [], 0.04 if winch_at[0] else 0.5)
            except InterruptedError:
                continue

            if mfd in rlist:
                try:
                    data = os.read(mfd, 32768)
                except OSError:
                    break
                if not data:
                    break
                os.write(1, data)

            if tty_fd in rlist:
                try:
                    data = os.read(tty_fd, 4096)
                except OSError:
                    break
                if not data:
                    break
                os.write(mfd, data)

            if winch_at[0] and (time.monotonic() - winch_at[0] >= 0.06):
                winch_at[0] = 0.0
                nr, nc = get_winsize(tty_fd)
                if nc == cur_cols:
                    if nr != cur_rows:
                        set_winsize(mfd, nr, nc)
                        cur_rows = nr
                else:
                    do_reflow(nr, nc)
    finally:
        if saved_tcattr is not None and tty_fd is not None:
            try:
                termios.tcsetattr(tty_fd, termios.TCSADRAIN, saved_tcattr)
            except OSError:
                pass
        if mfd is not None:
            try:
                os.close(mfd)
            except OSError:
                pass
        if child_pid is not None and not child_reaped[0]:
            try:
                os.kill(child_pid, signal.SIGTERM)
            except OSError:
                pass
            try:
                os.waitpid(child_pid, 0)
            except ChildProcessError:
                pass
        if own_tty and tty_fd is not None:
            try:
                os.close(tty_fd)
            except OSError:
                pass
        shutil.rmtree(td, ignore_errors=True)


main()
PYEOF
    python3 -c "$code" "$mode" "$auto_quit" "$@"
}

bat() {
    if [[ $- != *i* || ! -t 1 || "${BAT_PAGING:-}" == "never" || -n "${BAT_PAGER:-}" ]] \
        || ! command -v python3 >/dev/null 2>&1 || ! command -v less >/dev/null 2>&1; then
        command bat "$@"
        return
    fi

    local auto_quit=1 arg next_paging=0
    [[ "${BAT_PAGING:-}" == "always" ]] && auto_quit=0
    [[ "${1:-}" == "cache" ]] && { command bat "$@"; return; }

    for arg in "$@"; do
        if [[ $next_paging -eq 1 ]]; then
            next_paging=0
            case "$arg" in
                never) command bat "$@"; return ;;
                always) auto_quit=0 ;;
            esac
            continue
        fi
        case "$arg" in
            --) break ;;
            --paging) next_paging=1 ;;
            --paging=always) auto_quit=0 ;;
            --paging=never | -P | -pp | -ppp | -h | --help | -V | --version | -L | --list-languages | --list-themes | --diagnostic | --completion | --completion=* | -u | --unbuffered | --pager | --pager=* | --terminal-width | --terminal-width=* | --acknowledgements)
                command bat "$@"
                return
                ;;
        esac
    done

    _reflow_pager bat "$auto_quit" "$@"
}

man() {
    if [[ $- != *i* || ! -t 1 || $# -eq 0 ]] \
        || ! command -v python3 >/dev/null 2>&1 || ! command -v less >/dev/null 2>&1; then
        command man "$@"
        return
    fi

    local arg
    for arg in "$@"; do
        case "$arg" in
            --) break ;;
            -h | --help | -k | --apropos | -f | --whatis | -w | -W | --where | -a | -l | -c | -T | -T* | -O | -O* | -K | -V | --version)
                command man "$@"
                return
                ;;
        esac
    done

    _reflow_pager man 0 "$@"
}

md() {
    local args=("$@")

    [ $# -gt 0 ] || [ -t 0 ] || args=(-)

    if [ ! -t 1 ]; then
        glow "${args[@]}"
        return
    fi

    if [ ${#args[@]} -eq 0 ] || ! command -v python3 >/dev/null 2>&1 || ! command -v less >/dev/null 2>&1; then
        glow -p "${args[@]}"
        return
    fi

    local -a pass=()
    local arg
    for arg in "${args[@]}"; do
        case "$arg" in
            -p | --pager) continue ;;
            -h | --help | -v | --version | -t | --tui | completion | config | help)
                glow "${args[@]}"
                return
                ;;
            -w | --width | --width=*)
                glow -p "${args[@]}"
                return
                ;;
            *)
                if [ -d "$arg" ]; then
                    glow -p "${args[@]}"
                    return
                fi
                pass+=("$arg")
                ;;
        esac
    done

    if [ ${#pass[@]} -eq 0 ]; then
        glow -p "${args[@]}"
        return
    fi

    _reflow_pager glow 0 "${pass[@]}"
}

peek() {
    if [[ $# -lt 1 ]]; then
        printf 'Usage: peek <archive>\n' >&2
        return 2
    fi

    local file="$1"
    if [[ ! -e "$file" ]]; then
        printf 'peek: file not found: %s\n' "$file" >&2
        return 2
    fi

    local mime=""
    if command -v file >/dev/null 2>&1; then
        mime=$(file -Lb --mime-type "$file" 2>/dev/null || true)
    fi

    case "$mime" in
        application/zip)
            if command -v unzip >/dev/null 2>&1; then
                unzip -l -- "$file"
            else
                printf 'peek: unzip not installed\n' >&2
                return 4
            fi
            return $?
            ;;

        application/vnd.rar | application/x-rar | application/x-rar-compressed)
            if command -v unrar >/dev/null 2>&1; then
                unrar l -- "$file"
            elif command -v rar >/dev/null 2>&1; then
                rar l -- "$file"
            else
                printf 'peek: rar/unrar not installed\n' >&2
                return 4
            fi
            return $?
            ;;

        application/x-7z-compressed)
            if command -v 7z >/dev/null 2>&1; then
                7z l -- "$file"
            else
                printf 'peek: 7z not installed\n' >&2
                return 4
            fi
            return $?
            ;;

        application/gzip | application/x-gzip)
            tar -tvzf "$file"
            return $?
            ;;
        application/x-bzip2)
            tar -tvjf "$file"
            return $?
            ;;
        application/x-xz | application/x-compress* | application/x-lzip)
            tar -tvf "$file"
            return $?
            ;;
        application/x-lz4 | application/lz4)
            if tar --help 2>&1 | grep -q -- '-I '; then
                tar -I 'lz4 -d -c' -tvf "$file"
            elif command -v lz4 >/dev/null 2>&1; then
                lz4 -d -c -- "$file" | tar -tvf -
            else
                printf 'peek: lz4 support missing (install lz4)\n' >&2
                return 4
            fi
            return $?
            ;;
        application/x-zstd | application/zstd)
            if tar --help 2>&1 | grep -q -- '-I '; then
                tar -I 'zstd -d -c' -tvf "$file"
            elif command -v zstd >/dev/null 2>&1; then
                zstd -d -c -- "$file" | tar -tvf -
            else
                printf 'peek: zstd support missing (install zstd)\n' >&2
                return 4
            fi
            return $?
            ;;
        application/x-tar)
            tar -tvf "$file"
            return $?
            ;;
    esac

    case "$file" in
        *.zip)
            command -v unzip >/dev/null && unzip -l -- "$file" && return 0
            ;;
        *.rar)
            if command -v unrar >/dev/null; then
                unrar l -- "$file" && return 0
            elif command -v rar >/dev/null; then
                rar l -- "$file" && return 0
            fi
            ;;
        *.7z | *.7z.001)
            if command -v 7z >/dev/null 2>&1; then
                7z l -- "$file" && return 0
            fi
            ;;
        *.tar.gz | *.tgz)
            tar -tvzf "$file"
            return $?
            ;;
        *.tar.bz2 | *.tbz2)
            tar -tvjf "$file"
            return $?
            ;;
        *.tar.xz | *.txz)
            tar -tvJf "$file"
            return $?
            ;;
        *.tar.lz4 | *.tlz4)
            if command -v lz4 >/dev/null 2>&1; then
                lz4 -d -c -- "$file" | tar -tvf - && return 0
            fi
            ;;
        *.tar.zst | *.tzst)
            if command -v zstd >/dev/null 2>&1; then
                zstd -d -c -- "$file" | tar -tvf - && return 0
            fi
            ;;
        *.tar)
            tar -tvf "$file"
            return $?
            ;;
    esac

    printf 'peek: unknown format or missing tools\n' >&2
    return 5
}

### Programming help

activate() {
    local venv_dir="${1:-.venv}"
    local pybin=""

    if [ ! -d "$venv_dir" ]; then
        if command -v python3 >/dev/null 2>&1; then
            pybin="python3"
        elif command -v python >/dev/null 2>&1; then
            pybin="python"
        else
            echo "No python or python3 found."
            return 1
        fi

        echo "Creating virtual environment in: $venv_dir"
        "$pybin" -m venv "$venv_dir" || return 1
    fi

    if [ ! -f "$venv_dir/bin/activate" ]; then
        echo "Found '$venv_dir', but it does not look like a valid venv."
        return 1
    fi

    source "$venv_dir/bin/activate"
}

workon() {
    activate ".venv"
}

minify() (
    set -Eeuo pipefail

    local DIST="${1:-dist}"

    command -v esbuild >/dev/null 2>&1 || {
        echo "Error: esbuild is not installed."
        return 1
    }

    command -v rsync >/dev/null 2>&1 || {
        echo "Error: rsync is not installed."
        return 1
    }

    rm -rf "$DIST"
    mkdir -p "$DIST"

    rsync -a \
        --exclude='.git' \
        --exclude='.github' \
        --exclude='.gitlab' \
        --exclude='.svn' \
        --exclude='node_modules' \
        --exclude="$DIST" \
        --exclude='.cache' \
        --exclude='.vscode' \
        --exclude='.idea' \
        --exclude='coverage' \
        --exclude='tmp' \
        ./ "$DIST/"

    find . \
        \( -name .git -o -name .github -o -name .gitlab -o -name .svn -o -name node_modules \
        -o -name .cache -o -name .vscode -o -name .idea -o -name coverage -o -name tmp -o -path "./$DIST" \) -prune -o \
        -type f \
        \( -name '*.js' -o -name '*.css' \) \
        -print \
        | while IFS= read -r file; do

            local out="$DIST/${file#./}"
            mkdir -p "$(dirname "$out")"

            printf 'Minifying %s\n' "$file"

            esbuild "$file" \
                --minify \
                --legal-comments=none \
                --outfile="$out"
        done

    echo
    echo "Minified website written to $DIST/"
)

gitrepo() {
    if [ -z "${1:-}" ]; then
        echo "Usage: gitrepo <repo-name>"
        return 1
    fi

    local repo="$1"
    local codeberg_user github_user
    codeberg_user=$(_secret CODEBERG_USER)
    github_user=$(_secret GITHUB_USER)
    if [ -z "$codeberg_user" ] || [ -z "$github_user" ]; then
        printf '%s\n' "Set CODEBERG_USER and GITHUB_USER in ~/.config/secrets/env first." >&2
        return 1
    fi

    # origin fetches from GitHub, where merges happen, and pushes to both.
    git remote add origin "git@github.com:${github_user}/${repo}.git"
    git remote add github "git@github.com:${github_user}/${repo}.git"

    git remote set-url --push origin "git@github.com:${github_user}/${repo}.git"
    git remote set-url --add --push origin "ssh://git@codeberg.org/${codeberg_user}/${repo}.git"

    echo "Configured remotes for ${repo}:"
    git remote -v
}

gitremake() {
    if [[ $# -ne 2 ]]; then
        echo 'Usage: gitremake <branch-name> "commit message"'
        return 1
    fi

    local new_branch="$1"
    local message="$2"
    local old_branch
    local temp_branch="__gitremake__"

    if ! git rev-parse --is-inside-work-tree &>/dev/null; then
        echo "Error: not inside a Git repository."
        return 1
    fi

    if [[ -n "$(git status --porcelain)" ]]; then
        echo "Error: working tree is not clean."
        return 1
    fi

    old_branch="$(git branch --show-current)"

    if [[ -z "$old_branch" ]]; then
        echo "Error: not currently on a branch."
        return 1
    fi

    if git show-ref --verify --quiet "refs/heads/$temp_branch"; then
        temp_branch="__gitremake__-$(date +%s)-$RANDOM"
        while git show-ref --verify --quiet "refs/heads/$temp_branch"; do
            temp_branch="__gitremake__-$(date +%s)-$RANDOM"
        done
    fi

    echo "Old branch:   $old_branch"
    echo "New branch:   $new_branch"
    echo "Commit:       $message"
    echo "Temp branch:  $temp_branch"

    read -r -p "Continue? [y/N] " confirm
    [[ "$confirm" == "y" || "$confirm" == "Y" ]] || return 1

    git checkout --orphan "$temp_branch" || return 1

    git add -A || return 1
    git commit --no-verify -m "$message" || return 1

    while IFS= read -r branch; do
        [[ "$branch" == "$temp_branch" ]] && continue
        git branch -D "$branch" || return 1
    done < <(git branch --format='%(refname:short)')

    git branch -m "$new_branch" || return 1

    git push --force -u origin "$new_branch"
}

gitdiff() {
    local base_commit

    if [ -n "$1" ] && git rev-parse --verify "$1^{commit}" >/dev/null 2>&1; then
        base_commit="$1"
        shift
    else
        local me
        me=$(git config user.email)

        if [ -z "$me" ]; then
            echo "Error: git user.email is not configured." >&2
            return 1
        fi

        base_commit=$(git log --author="$me" -n 1 --format="%H" 2>/dev/null)

        if [ -z "$base_commit" ]; then
            echo "No commits found by $me in current branch history." >&2
            return 1
        fi
    fi

    git diff "$base_commit" HEAD "$@"
}

gitgraph() {
    if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        echo "Not inside a git repository."
        return 1
    fi

    echo "=== Commit graph ==="
    git log --graph --decorate=full --all --boundary --date-order \
        --pretty=format:'%C(auto)%h%Creset %C(bold blue)%d%Creset %s %Cgreen(%cr)%Creset %C(dim white)- %an%Creset' \
        --abbrev-commit

    echo
    echo "=== Reflog (checkout / branch creation history) ==="
    git reflog --all --date=relative \
        --pretty=format:'%C(auto)%h%Creset %C(yellow)%gd%Creset %gs %Cgreen(%cr)%Creset' 2>/dev/null
}

gitrecurse() {
    local msg="${1:-update}"

    if ! command -v gitrecurse-repo >/dev/null 2>&1; then
        echo "gitrecurse: gitrecurse-repo is not installed on this machine" >&2
        return 127
    fi

    # Reversed pre-order is deepest first, so every parent commits its submodules' new commits.
    git submodule foreach --recursive --quiet 'printf "%s\n" "$toplevel/$sm_path"' | tac | while IFS= read -r sub; do
        (cd "$sub" && gitrecurse-repo "$msg")
    done

    gitrecurse-repo "$msg"
}

gitpr() {
    if [ -z "$1" ]; then
        echo 'Usage: gitpr "title" ["body"]' >&2
        return 1
    fi

    if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        echo "Error: not inside a Git repository." >&2
        return 1
    fi

    if ! command -v gh >/dev/null 2>&1 || ! command -v tea >/dev/null 2>&1; then
        echo "Error: both gh and tea are required." >&2
        return 1
    fi

    if [ -z "$(tea login list -o simple 2>/dev/null)" ]; then
        echo "Error: no gitea login configured, run: tea login add" >&2
        return 1
    fi

    local title="$1"
    local body="${2:-}"
    local branch base

    branch="$(git branch --show-current)"

    if [ -z "$branch" ]; then
        echo "Error: not currently on a branch." >&2
        return 1
    fi

    base="$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)"
    base="${base#origin/}"

    if [ -z "$base" ]; then
        base="$(git config --get init.defaultBranch)"
        base="${base:-main}"
    fi

    if [ "$branch" = "$base" ]; then
        echo "Error: current branch is the base branch ($base)." >&2
        return 1
    fi

    git push -u origin "$branch" || return 1

    local monitor=0
    [[ $- == *m* ]] && monitor=1
    set +m

    local gh_log tea_log gh_pid tea_pid gh_rc tea_rc

    gh_log="$(mktemp)"
    tea_log="$(mktemp)"

    gh pr create --base "$base" --head "$branch" --title "$title" --body "$body" >"$gh_log" 2>&1 &
    gh_pid=$!

    tea pr create --remote origin --base "$base" --head "$branch" --title "$title" --description "$body" >"$tea_log" 2>&1 &
    tea_pid=$!

    wait "$gh_pid"
    gh_rc=$?

    wait "$tea_pid"
    tea_rc=$?

    [ "$monitor" -eq 1 ] && set -m

    echo "=== GitHub ==="
    cat "$gh_log"

    echo "=== Codeberg ==="
    cat "$tea_log"

    rm -f "$gh_log" "$tea_log"

    [ "$gh_rc" -eq 0 ] && [ "$tea_rc" -eq 0 ]
}

# pv shows transfer progress where it's installed; elsewhere the data just passes through.
_progress() { if command -v pv >/dev/null 2>&1; then pv "$@"; else cat; fi; }

rpi-up() {
    if [ $# -lt 1 ] || [ $# -gt 2 ]; then
        echo "Usage: rpi-up <local_path> [remote_dir]"
        echo "  remote_dir defaults to the Pi home; relative paths start there"
        return 1
    fi

    local src="${1%/}"
    local dest="${2:-.}"

    if [ ! -e "$src" ]; then
        echo "rpi-up: not found: $src" >&2
        return 1
    fi

    tar -c -C "$(dirname -- "$src")" -- "$(basename -- "$src")" \
        | _progress -s "$(du -sb -- "$src" | cut -f1)" \
        | rpi "mkdir -p -- $(printf '%q' "$dest") && tar -x -C $(printf '%q' "$dest")"
}

rpi-dl() {
    if [ $# -lt 1 ] || [ $# -gt 2 ]; then
        echo "Usage: rpi-dl <remote_path> [local_dir]"
        echo "  relative remote paths start at the Pi home"
        return 1
    fi

    local src="${1%/}"
    local dest="${2:-.}"

    mkdir -p -- "$dest" || return 1

    rpi "cd $(printf '%q' "$(dirname -- "$src")") && tar -c -- $(printf '%q' "$(basename -- "$src")")" </dev/null \
        | _progress \
        | tar -x -C "$dest" -- "$(basename -- "$src")" # only the asked name: the far side builds the archive
}

rpi-ls() {
    rpi "ls -- $(printf '%q' "${1:-.}")"
}

_tar_from_stdin() {
    tar -tvf - 2>/dev/null || {
        printf 'tpeek: tar failed to read from stdin\n' >&2
        return 3
    }
}

c() {
    if [ $# -eq 0 ]; then
        echo "Usage: c [v|vv|vvv|sv|svv|svvv|dbg|sdbg] file1.cpp [file2.cpp ...]"
        return 1
    fi

    local search verbosity dbg token rest main output std_flag
    local -a files common_opts driver_verbose linker_verbose warn_flags extra_flags sanitizer_flags debug_flags cmd

    search=false
    verbosity=1
    dbg=false

    token="$1"
    case "$token" in
        sdbg | SDBG | Sdbg)
            search=true
            dbg=true
            shift
            ;;
        dbg | gdb | debug)
            dbg=true
            shift
            ;;
        svv | svvv | sv)
            rest="${token#s}"
            verbosity=${#rest}
            search=true
            shift
            ;;
        vvv | vv | v)
            verbosity=${#token}
            shift
            ;;
        *)
            if [ -f "$token" ] || [[ "$token" == *.cpp || "$token" == *.cc || "$token" == *.cxx || "$token" == *.c++ ]]; then
                verbosity=1
                search=false
            fi
            ;;
    esac

    if [ $# -eq 0 ]; then
        echo "Error: no source file given."
        return 1
    fi

    files=("$@")
    main="${files[0]}"
    output="${main%.*}"

    std_flag="-std=gnu++26"
    common_opts=(-pipe)

    driver_verbose=()
    linker_verbose=()
    warn_flags=()
    extra_flags=()
    sanitizer_flags=()
    debug_flags=()

    if [ "$dbg" = true ]; then
        debug_flags=(-g -O0 -ggdb -fno-omit-frame-pointer -rdynamic)
        warn_flags=(-Wall -Wextra -Wpedantic)
    else
        case "$verbosity" in
            1)
                warn_flags=(-Wall -Wextra)
                extra_flags=(-O2)
                ;;
            2)
                warn_flags=(-Wall -Wextra -Wpedantic -Wshadow -Wconversion -Wsign-conversion -Wformat=2 -Wnull-dereference -Wdouble-promotion)
                extra_flags=(-O2 -ftemplate-backtrace-limit=0 -fconcepts-diagnostics-depth=10)
                ;;
            3)
                warn_flags=(-Wall -Wextra -Wpedantic -Wshadow -Wconversion -Wsign-conversion -Wformat=2 -Wnull-dereference -Wdouble-promotion -Wold-style-cast -Wcast-align -Wformat-security -Wredundant-decls -Wlogical-op -Werror)
                extra_flags=(-O2 -g -ftemplate-backtrace-limit=0 -fconcepts-diagnostics-depth=10)
                sanitizer_flags=(-fsanitize=address,undefined -fno-omit-frame-pointer)
                ;;
            *)
                warn_flags=(-Wall -Wextra)
                extra_flags=(-O2)
                ;;
        esac
    fi

    if [ "$search" = true ]; then
        driver_verbose=(-v)
        linker_verbose=(-Wl,--verbose)
    fi

    cmd=(g++ "$std_flag" "${common_opts[@]}" "${warn_flags[@]}" "${extra_flags[@]}")

    if [ "$dbg" = true ]; then
        cmd+=("${debug_flags[@]}")
    fi

    if [ "${#sanitizer_flags[@]}" -ne 0 ] && [ "$dbg" != true ]; then
        cmd+=("${sanitizer_flags[@]}")
    fi

    if [ "${#driver_verbose[@]}" -ne 0 ]; then
        cmd+=("${driver_verbose[@]}")
    fi

    cmd+=("${files[@]}")

    if [ "${#linker_verbose[@]}" -ne 0 ]; then
        cmd+=("${linker_verbose[@]}")
    fi

    cmd+=(-o "$output")

    printf 'Compiling: %s\n' "${cmd[*]}"
    "${cmd[@]}"
}

rustdoc_search() {
    for cmd in rg fzf bat w3m; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            printf 'Error: required command not found: %s\n' "$cmd" >&2
            return 127
        fi
    done

    local MODE=""
    local BROWSER_MODE=0
    local DOC_BASE TOOLCHAIN
    local RBE INTRO BOOK REF STD
    local QUERY lc
    local DOC_TMPLIST
    local DOC_SELECTED_LINE DOC_SELECTED_REL DOC_SELECTED_ABS

    if [ "$1" = "i" ]; then
        BROWSER_MODE=1
        shift
    fi

    if [ "$1" = "c" ] || [ "$1" = "cc" ]; then
        MODE="$1"
        shift

        if [ -z "$1" ]; then
            printf 'Usage: rdoc %s <crate-name>\n' "$MODE" >&2
            return 2
        fi

        local crate="$1"
        local docs_url="https://docs.rs/${crate}/latest/"
        local crates_url="https://crates.io/crates/${crate}"

        if [ "$MODE" = "cc" ]; then
            if command -v xdg-open >/dev/null 2>&1; then
                xdg-open "$docs_url" >/dev/null 2>&1 &
                return 0
            else
                w3m "$docs_url" || w3m "$crates_url"
                return 0
            fi
        else
            if command -v xmllint >/dev/null 2>&1; then
                local tmp frag
                tmp="$(mktemp --suffix=.html)" || tmp="/tmp/rdoc.$$"
                frag="$(mktemp --suffix=.html)" || frag="/tmp/rdoc_frag.$$"

                if curl -Ls "$docs_url" | xmllint --html --xpath '//main' - 2>/dev/null >"$frag"; then
                    {
                        printf '%s\n' '<!doctype html><html><head>'
                        printf '%s\n' "<base href=\"$docs_url\">"
                        printf '%s\n' '</head><body>'
                        cat "$frag"
                        printf '%s\n' '</body></html>'
                    } >"$tmp"
                    w3m -T text/html "$tmp"
                else
                    curl -Ls "$docs_url" >"$tmp"
                    if command -v perl >/dev/null 2>&1; then
                        perl -0777 -pe "s/(<head[^>]*>)/\$1<base href=\"$docs_url\">/i" "$tmp" >"${tmp}.withbase" && mv "${tmp}.withbase" "$tmp"
                    else
                        sed -E "0,/<head[^>]*>/s//&<base href=\"$docs_url\">/" "$tmp" >"${tmp}.withbase" 2>/dev/null && mv "${tmp}.withbase" "$tmp" || true
                    fi
                    w3m -T text/html "$tmp"
                fi

                rm -f "$frag" "$tmp"
            else
                w3m "$docs_url"
            fi
            return 0
        fi
    fi

    TOOLCHAIN="$(rustup show active-toolchain 2>/dev/null | awk '{print $1}' || true)"
    if [ -n "$TOOLCHAIN" ]; then
        DOC_BASE="$HOME/.rustup/toolchains/$TOOLCHAIN/share/doc/rust/html"
    fi

    if [ -z "$DOC_BASE" ] || [ ! -d "$DOC_BASE" ]; then
        DOC_BASE="$(find "$HOME/.rustup/toolchains" -type d -path '*/share/doc/rust/html' 2>/dev/null | head -n1 || true)"
    fi

    if [ -z "$DOC_BASE" ] || [ ! -d "$DOC_BASE" ]; then
        printf 'Rust docs not found under %s. Install with rustup component add rust-docs or point DOC_BASE manually.\n' "$HOME/.rustup/toolchains" >&2
        return 1
    fi

    RBE="$DOC_BASE/rust-by-example/index.html"
    INTRO="$DOC_BASE/rust-by-example/hello.html"
    BOOK="$DOC_BASE/book/index.html"
    REF="$DOC_BASE/reference/index.html"
    STD="$DOC_BASE/std/index.html"

    QUERY="$*"
    lc="${QUERY,,}"

    if [ -z "$QUERY" ]; then
        if [ -f "$RBE" ]; then
            if command -v xdg-open >/dev/null 2>&1; then
                xdg-open "$RBE" >/dev/null 2>&1 &
                return 0
            else
                w3m "$RBE"
                return 0
            fi
        else
            printf 'Rust By Example not found at: %s\n' "$RBE" >&2
            return 1
        fi
    fi

    case "$lc" in
        intro | introduction)
            if [ -f "$INTRO" ]; then
                if command -v xdg-open >/dev/null 2>&1; then
                    xdg-open "$INTRO" >/dev/null 2>&1 &
                    return 0
                else
                    w3m "$INTRO"
                    return 0
                fi
            fi
            ;;
        book)
            if [ -f "$BOOK" ]; then
                if command -v xdg-open >/dev/null 2>&1; then
                    xdg-open "$BOOK" >/dev/null 2>&1 &
                    return 0
                else
                    w3m "$BOOK"
                    return 0
                fi
            fi
            ;;
        reference | ref)
            if [ -f "$REF" ]; then
                if command -v xdg-open >/dev/null 2>&1; then
                    xdg-open "$REF" >/dev/null 2>&1 &
                    return 0
                else
                    w3m "$REF"
                    return 0
                fi
            fi
            ;;
        std | standard | library)
            if [ -f "$STD" ]; then
                if command -v xdg-open >/dev/null 2>&1; then
                    xdg-open "$STD" >/dev/null 2>&1 &
                    return 0
                else
                    w3m "$STD"
                    return 0
                fi
            fi
            ;;
        by-example | rbe)
            if [ -f "$RBE" ]; then
                if command -v xdg-open >/dev/null 2>&1; then
                    xdg-open "$RBE" >/dev/null 2>&1 &
                    return 0
                else
                    w3m "$RBE"
                    return 0
                fi
            fi
            ;;
    esac

    local files=()
    mapfile -t files < <(
        rg -l --hidden --color=never -S --no-messages \
            --glob '!.git' --glob '!target' --glob '!**/node_modules/**' \
            -- "$QUERY" "$DOC_BASE" 2>/dev/null
    )

    if [ ${#files[@]} -eq 0 ]; then
        printf 'No matches found in %s for: %s\n' "$DOC_BASE" "$QUERY" >&2
        return 1
    fi

    local filtered=()
    local DOC_ABS_PATH DOC_REL_PATH DOC_SKIP DOC_COMP
    local IFS

    for DOC_ABS_PATH in "${files[@]}"; do
        if [ "$DOC_ABS_PATH" = "$DOC_BASE" ]; then
            DOC_REL_PATH="$(basename "$DOC_ABS_PATH")"
        else
            DOC_REL_PATH="${DOC_ABS_PATH#"$DOC_BASE"/}"
        fi

        DOC_SKIP=0
        IFS='/'
        read -r -a DOC_COMPS <<<"$DOC_REL_PATH"
        for DOC_COMP in "${DOC_COMPS[@]}"; do
            if [[ "$DOC_COMP" =~ ^[a-z]{2}$ && "$DOC_COMP" != "en" ]]; then
                DOC_SKIP=1
                break
            fi
        done

        if [ "$DOC_SKIP" -eq 0 ]; then
            filtered+=("$DOC_ABS_PATH")
        fi
    done

    if [ ${#filtered[@]} -gt 0 ]; then
        files=("${filtered[@]}")
    fi

    if [ ${#files[@]} -eq 0 ]; then
        printf 'No matches found in %s for: %s\n' "$DOC_BASE" "$QUERY" >&2
        return 1
    fi

    DOC_TMPLIST="$(mktemp)" || DOC_TMPLIST="/tmp/rdoc_list.$$"

    local DOC_DISPLAY_PATH
    for DOC_ABS_PATH in "${files[@]}"; do
        if [ "$DOC_ABS_PATH" = "$DOC_BASE" ]; then
            DOC_REL_PATH="$(basename "$DOC_ABS_PATH")"
        else
            DOC_REL_PATH="${DOC_ABS_PATH#"$DOC_BASE"/}"
        fi
        DOC_DISPLAY_PATH="$DOC_REL_PATH"
        printf '%s\t%s\n' "$DOC_DISPLAY_PATH" "$DOC_ABS_PATH" >>"$DOC_TMPLIST"
    done

    rdoc_open_html() {
        local DOC_OPEN_ABS="$1"
        local DOC_OPEN_DIR DOC_OPEN_BASE DOC_OPEN_TMP DOC_OPEN_FRAG

        DOC_OPEN_DIR="$(dirname "$DOC_OPEN_ABS")"
        DOC_OPEN_BASE="file://$DOC_OPEN_DIR/"

        if [ "$BROWSER_MODE" -eq 1 ] && command -v xdg-open >/dev/null 2>&1; then
            xdg-open "$DOC_OPEN_ABS" >/dev/null 2>&1 &
            return 0
        fi

        if ! command -v xmllint >/dev/null 2>&1; then
            w3m "$DOC_OPEN_ABS"
            return 0
        fi

        DOC_OPEN_TMP="$(mktemp --suffix=.html)" || DOC_OPEN_TMP="/tmp/rdoc_open.$$"
        DOC_OPEN_FRAG="$(mktemp --suffix=.html)" || DOC_OPEN_FRAG="/tmp/rdoc_open_frag.$$"

        if xmllint --html --xpath '//main' "$DOC_OPEN_ABS" 2>/dev/null >"$DOC_OPEN_FRAG"; then
            {
                printf '%s\n' '<!doctype html><html><head>'
                printf '%s\n' "<base href=\"$DOC_OPEN_BASE\">"
                printf '%s\n' '</head><body>'
                cat "$DOC_OPEN_FRAG"
                printf '%s\n' '</body></html>'
            } >"$DOC_OPEN_TMP"
            w3m -T text/html "$DOC_OPEN_TMP"
            rm -f "$DOC_OPEN_FRAG" "$DOC_OPEN_TMP"
            return 0
        fi

        if xmllint --html --xpath '//article' "$DOC_OPEN_ABS" 2>/dev/null >"$DOC_OPEN_FRAG"; then
            {
                printf '%s\n' '<!doctype html><html><head>'
                printf '%s\n' "<base href=\"$DOC_OPEN_BASE\">"
                printf '%s\n' '</head><body>'
                cat "$DOC_OPEN_FRAG"
                printf '%s\n' '</body></html>'
            } >"$DOC_OPEN_TMP"
            w3m -T text/html "$DOC_OPEN_TMP"
            rm -f "$DOC_OPEN_FRAG" "$DOC_OPEN_TMP"
            return 0
        fi

        rm -f "$DOC_OPEN_FRAG" "$DOC_OPEN_TMP"
        w3m "$DOC_OPEN_ABS"
    }

    rdoc_preview() {
        local DOC_PREVIEW_LINE="$1"
        local DOC_PREVIEW_REL DOC_PREVIEW_ABS DOC_PREVIEW_COLS
        local DOC_PREVIEW_DIR tmp frag

        IFS=$'\t' read -r DOC_PREVIEW_REL DOC_PREVIEW_ABS <<<"$DOC_PREVIEW_LINE"

        [ -f "$DOC_PREVIEW_ABS" ] || {
            printf 'file not found: %s\n' "$DOC_PREVIEW_ABS"
            return 0
        }

        DOC_PREVIEW_COLS="$(tput cols 2>/dev/null || printf '80')"
        printf 'Relative: %s\nFull path: %s\n\n' "$DOC_PREVIEW_REL" "$DOC_PREVIEW_ABS"

        case "${DOC_PREVIEW_ABS##*.}" in
            html | htm)
                DOC_PREVIEW_DIR="$(dirname "$DOC_PREVIEW_ABS")"

                if command -v xmllint >/dev/null 2>&1; then
                    tmp="$(mktemp --suffix=.html)" || tmp="/tmp/rdoc_preview.$$"
                    frag="$(mktemp --suffix=.html)" || frag="/tmp/rdoc_preview_frag.$$"

                    if xmllint --html --xpath '//main' "$DOC_PREVIEW_ABS" 2>/dev/null >"$frag"; then
                        {
                            printf '%s\n' '<!doctype html><html><head>'
                            printf '%s\n' "<base href=\"file://$DOC_PREVIEW_DIR/\">"
                            printf '%s\n' '</head><body>'
                            cat "$frag"
                            printf '%s\n' '</body></html>'
                        } >"$tmp"
                        w3m -dump -T text/html -cols "$DOC_PREVIEW_COLS" "$tmp"
                        rm -f "$frag" "$tmp"
                        return 0
                    fi

                    if xmllint --html --xpath '//article' "$DOC_PREVIEW_ABS" 2>/dev/null >"$frag"; then
                        {
                            printf '%s\n' '<!doctype html><html><head>'
                            printf '%s\n' "<base href=\"file://$DOC_PREVIEW_DIR/\">"
                            printf '%s\n' '</head><body>'
                            cat "$frag"
                            printf '%s\n' '</body></html>'
                        } >"$tmp"
                        w3m -dump -T text/html -cols "$DOC_PREVIEW_COLS" "$tmp"
                        rm -f "$frag" "$tmp"
                        return 0
                    fi

                    rm -f "$frag" "$tmp"
                fi

                w3m -dump -T text/html -cols "$DOC_PREVIEW_COLS" "$DOC_PREVIEW_ABS"
                ;;
            md)
                bat --paging=never --style=numbers "$DOC_PREVIEW_ABS"
                ;;
            *)
                bat --paging=never --style=plain "$DOC_PREVIEW_ABS"
                ;;
        esac
    }

    export -f rdoc_preview rdoc_open_html 2>/dev/null || true

    DOC_SELECTED_LINE=$(
        fzf --prompt="RustDocs> " \
            --header="Base: $DOC_BASE  (Enter opens the file)" \
            --delimiter=$'\t' \
            --with-nth=1 \
            --preview-window='right:75%,wrap' \
            --preview 'bash -lc '\''rdoc_preview "$1"'\'' bash {}' \
            <"$DOC_TMPLIST"
    )

    rm -f "$DOC_TMPLIST"

    if [ -z "$DOC_SELECTED_LINE" ]; then
        return 130
    fi

    IFS=$'\t' read -r DOC_SELECTED_REL DOC_SELECTED_ABS <<<"$DOC_SELECTED_LINE"

    if [ -z "$DOC_SELECTED_ABS" ] || [ ! -f "$DOC_SELECTED_ABS" ]; then
        printf 'Selected file missing or invalid: %s\n' "$DOC_SELECTED_ABS" >&2
        return 1
    fi

    case "${DOC_SELECTED_ABS##*.}" in
        html | htm)
            rdoc_open_html "$DOC_SELECTED_ABS"
            ;;
        md)
            bat --paging=always --style=numbers "$DOC_SELECTED_ABS"
            ;;
        *)
            if [ -n "$PAGER" ]; then
                "$PAGER" "$DOC_SELECTED_ABS"
            else
                less -R "$DOC_SELECTED_ABS"
            fi
            ;;
    esac

    return 0
}

alias rdoc='rustdoc_search'

### AI tools

# The AI stack lives in two programs installed by local-ai-studio: ai-hub, the animated menu a bare `ai` opens,
# and ai-cli, every subcommand (ai on, ai stop, ai status, ai local, ai help ...).
ai() {
    if [ $# -eq 0 ] && [ -t 0 ] && [ -t 1 ] && command -v ai-hub >/dev/null 2>&1; then
        ai-hub
    else
        ai-cli "$@"
    fi
}

### Agent skills

# skillmode (a script on PATH) picks the skill set every coding agent loads; complete its modes.
command -v skillmode >/dev/null && complete -W "$(skillmode --modes)" skillmode
command -v agent-accounts >/dev/null && complete -W "ls add rm login order enable disable status env exec dirs sync pick mark-exhausted clear which" agent-accounts
command -v clanker >/dev/null && complete -W "claude agy codex copilot cursor vibe deepseek resume continue -a --account --pick-account" clanker

### Bluetooth

bt() {
    local action="${1:-status}"
    case "$action" in
        on | up | start)
            for svc in dbus bluetoothd; do
                if [ -d "/etc/sv/$svc" ] && [ ! -e "/var/service/$svc" ]; then
                    sudo ln -s "/etc/sv/$svc" "/var/service/$svc"
                fi
                [ -e "/var/service/$svc" ] && sudo sv up "$svc"
            done
            command -v rfkill >/dev/null 2>&1 && sudo rfkill unblock bluetooth || true
            command -v bluetoothctl >/dev/null 2>&1 \
                && printf 'power on\nagent on\ndefault-agent\nquit\n' | sudo bluetoothctl >/dev/null 2>&1 || true
            command -v hciconfig >/dev/null 2>&1 && sudo hciconfig hci0 up >/dev/null 2>&1 || true
            printf '%s\n' "Bluetooth started."
            ;;
        off | down | stop)
            command -v bluetoothctl >/dev/null 2>&1 \
                && printf 'disconnect\npower off\nquit\n' | sudo bluetoothctl --timeout 3 >/dev/null 2>&1 || true
            command -v hciconfig >/dev/null 2>&1 && sudo hciconfig hci0 down >/dev/null 2>&1 || true
            command -v rfkill >/dev/null 2>&1 && sudo rfkill block bluetooth || true
            if [ -e /var/service/bluetoothd ]; then
                sudo sv down bluetoothd
                sudo rm -f /var/service/bluetoothd
            fi
            printf '%s\n' "Bluetooth stopped and disabled."
            ;;
        status)
            printf '%-14s' "dbus"
            sv status dbus 2>/dev/null || printf '%s\n' "unavailable"
            printf '%-14s' "bluetoothd"
            sv status bluetoothd 2>/dev/null || printf '%s\n' "unavailable"
            command -v rfkill >/dev/null 2>&1 && rfkill list bluetooth 2>/dev/null | grep -E 'Soft blocked|Hard blocked' || true
            ;;
        *)
            printf '%s\n' "Usage: bt [on|off|status]" >&2
            return 2
            ;;
    esac
}

btup() { bt on; }
btdown() { bt off; }

### Virtualisation utilties

virt() {
    local action="${1:-status}" svc
    case "$action" in
        on | up | start)
            sudo mkdir -p /run/libvirt
            sudo chown root:root /run/libvirt
            for svc in libvirtd virtlogd virtlockd; do
                if [ -d "/etc/sv/$svc" ] && [ ! -e "/var/service/$svc" ]; then
                    sudo ln -s "/etc/sv/$svc" "/var/service/$svc"
                fi
                if [ -e "/var/service/$svc" ]; then
                    sudo sv up "$svc"
                elif command -v "$svc" >/dev/null 2>&1; then
                    sudo "$svc" --daemon
                fi
            done
            command -v virsh >/dev/null 2>&1 && virsh -c qemu:///system list --all
            ;;
        off | down | stop)
            for svc in virtlockd virtlogd libvirtd; do
                if [ -e "/var/service/$svc" ]; then
                    sudo sv down "$svc"
                    sudo rm -f "/var/service/$svc"
                elif pgrep -x "$svc" >/dev/null 2>&1; then
                    sudo pkill -x "$svc"
                fi
            done
            ;;
        status)
            for svc in libvirtd virtlogd virtlockd; do
                printf '%-12s' "$svc"
                sv status "$svc" 2>/dev/null || printf '%s\n' "unavailable"
            done
            command -v virsh >/dev/null 2>&1 && virsh -c qemu:///system list --all
            ;;
        *)
            printf '%s\n' "Usage: virt [on|off|status]" >&2
            return 2
            ;;
    esac
}

virtup() { virt on; }
virtdown() { virt off; }

vm() {
    local target="${1:-status}" action="${2:-}"
    if command -v vmlab >/dev/null 2>&1; then
        case "$target" in
            "" | status | ls | list)
                vmlab status
                ;;
            help | -h | --help)
                cat <<'EOF'
Usage:
  vm [status|ls]                   show VM states
  vm <VM>                          start VM and open its window (or attach if running)
  vm <VM> <cmd> [args]             run a vmlab command (start, stop, gui, ssh, sync, test, shot, input)
  vm start <VM> [--gui]            start a VM (headless by default; waits for SSH)
  vm gui <VM>                      open or attach to a VM window
  vm stop [VM|all]                 shut down a VM (default: all but kept ones; vmlab all stop --force: all)
  vm ssh <VM> [cmd...]             open an SSH shell or run one command (not win10)
  vm <VM> keep 4h [reason]         keep it running; a VM unused for 30 minutes stops by itself
VM: mac win win10 wayland hyprland systemd kde ubuntu cinnamon alpine
EOF
                ;;
            stop | down)
                vmlab "${action:-all}" stop
                ;;
            start | up)
                shift
                local os="${1:-}"
                [ -n "$os" ] || { printf '%s\n' "Usage: vm start <VM> [--gui]" >&2; return 2; }
                shift
                vmlab "$os" start "$@"
                ;;
            gui | open | view)
                [ -n "$action" ] || { printf '%s\n' "Usage: vm gui <VM>" >&2; return 2; }
                vmlab "$action" gui
                ;;
            ssh)
                shift
                local os="${1:-}"
                [ -n "$os" ] || { printf '%s\n' "Usage: vm ssh <VM> [cmd...]" >&2; return 2; }
                shift
                vmlab "$os" ssh "$@"
                ;;
            mac | win | win10 | wayland | hyprland | systemd | kde | ubuntu | cinnamon | alpine)
                shift
                if [ $# -eq 0 ]; then
                    vmlab "$target" gui
                else
                    vmlab "$target" "$@"
                fi
                ;;
            *)
                vmlab "$@"
                ;;
        esac
        return
    fi

    local vm_dir="${VM_DIR:-$HOME/vms}"
    case "$target" in
        status | ls | list)
            command -v virsh >/dev/null 2>&1 && virsh -c qemu:///system list --all
            [ -d "$vm_dir" ] && find "$vm_dir" -maxdepth 2 -name '*.conf' -printf 'quickemu: %f\n' 2>/dev/null
            ;;
        *)
            if [ -f "$vm_dir/$target.conf" ] && command -v quickemu >/dev/null 2>&1; then
                (cd "$vm_dir" && quickemu --vm "$target.conf" "${@:2}")
            elif command -v virsh >/dev/null 2>&1; then
                virsh -c qemu:///system start "$target"
            else
                printf '%s\n' "vm: neither vmlab nor virsh/quickemu found" >&2
                return 1
            fi
            ;;
    esac
}

_vm_complete() {
    local cur="${COMP_WORDS[COMP_CWORD]}" prev="${COMP_WORDS[COMP_CWORD - 1]}"
    if [ "$COMP_CWORD" -eq 1 ]; then
        mapfile -t COMPREPLY < <(compgen -W "status ls mac win win10 wayland hyprland systemd kde ubuntu cinnamon alpine start stop gui ssh help" -- "$cur")
    elif [ "$COMP_CWORD" -eq 2 ]; then
        case "$prev" in
            mac | win) mapfile -t COMPREPLY < <(compgen -W "gui start stop keep ssh sync test shot input" -- "$cur") ;;
            wayland | hyprland | systemd | kde | ubuntu | cinnamon | alpine) mapfile -t COMPREPLY < <(compgen -W "gui start stop keep ssh sync test shot input create" -- "$cur") ;;
            win10) mapfile -t COMPREPLY < <(compgen -W "gui start stop keep shot input" -- "$cur") ;;
            stop | down) mapfile -t COMPREPLY < <(compgen -W "mac win win10 wayland hyprland systemd kde ubuntu cinnamon alpine all" -- "$cur") ;;
            start | up | gui | open | view) mapfile -t COMPREPLY < <(compgen -W "mac win win10 wayland hyprland systemd" -- "$cur") ;;
            ssh) mapfile -t COMPREPLY < <(compgen -W "mac win wayland hyprland systemd" -- "$cur") ;;
        esac
    fi
}
complete -F _vm_complete vm

### Other useful commands

a() { audio-toggle; }

cc() {
    [[ $- == *i* ]] || {
        command cc "$@"
        return
    }
    if [[ $# -ne 3 ]]; then
        echo "Usage: cc <amount> <from_currency> <to_currency>" >&2
        return 1
    fi

    local amount="$1"
    local from="${2^^}"
    local to="${3^^}"
    local response rate result

    if ! [[ "$amount" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
        echo "Error: amount must be a positive number" >&2
        return 1
    fi

    response="$(curl -fsS "https://api.frankfurter.dev/v2/rate/$from/$to")" || {
        echo "Error: API request failed" >&2
        return 1
    }

    rate="$(jq -er '.rate' <<<"$response")" || {
        echo "Error: unexpected API response" >&2
        return 1
    }

    result="$(awk -v amount="$amount" -v rate="$rate" 'BEGIN { printf "%.2f", amount * rate }')"
    printf "%s %s -> %s %s\n" "$amount" "$from" "$result" "$to"
}

tz() {
    if [[ $# -ne 3 ]]; then
        echo "Usage: tz HH:MM FROM_TZ TO_TZ"
        echo "Example: tz 12:30 BST CEST"
        return 1
    fi

    local time="${1,,}"
    local from="${2^^}"
    local to="${3^^}"
    local date_today
    local from_zone
    local to_zone

    # Fixed offsets: a city zone would apply whatever DST is in effect today (EST would act as EDT in July).
    # Etc/GMT signs are inverted: Etc/GMT+5 is UTC-5.
    declare -A zones=(
        [UTC]="UTC"
        [GMT]="UTC"
        [BST]="Etc/GMT-1"
        [CET]="Etc/GMT-1"
        [CEST]="Etc/GMT-2"
        [WET]="UTC"
        [WEST]="Etc/GMT-1"
        [EET]="Etc/GMT-2"
        [EEST]="Etc/GMT-3"

        [EST]="Etc/GMT+5"
        [EDT]="Etc/GMT+4"
        [CST]="Etc/GMT+6"
        [CDT]="Etc/GMT+5"
        [MST]="Etc/GMT+7"
        [MDT]="Etc/GMT+6"
        [PST]="Etc/GMT+8"
        [PDT]="Etc/GMT+7"

        [JST]="Etc/GMT-9"
        [KST]="Etc/GMT-9"
        [IST]="Asia/Kolkata"
        [AEST]="Etc/GMT-10"
        [AEDT]="Etc/GMT-11"
    )

    from_zone="${zones[$from]}"
    to_zone="${zones[$to]}"

    if [[ -z "$from_zone" ]]; then
        echo "Unknown source timezone: $from"
        return 1
    fi

    if [[ -z "$to_zone" ]]; then
        echo "Unknown target timezone: $to"
        return 1
    fi

    if [[ ! "$time" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]]; then
        echo "Invalid time: $1 (use HH:MM)"
        return 1
    fi

    date_today=$(date +%Y-%m-%d)

    TZ="$to_zone" date -d "TZ=\"$from_zone\" $date_today $time" "+$to: %H:%M"
}

# Keybindings
bind '"\C-h": backward-kill-word'

# Rust/cargo
. "$HOME/.cargo/env" 2>/dev/null || true

# Nvm
export NVM_DIR="$HOME/.config/nvm"
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh"
[ -s "$NVM_DIR/bash_completion" ] && . "$NVM_DIR/bash_completion"

# Aliases
alias ..='z ..'
alias ...='z ../..'
alias ....='z ../../..'
alias .....='z ../../../..'
alias zz='zi'

alias r='bat'
alias e='nvim'
alias m='micro'
alias ee='micro'
alias disk='gdu'
alias nano='micro'
alias pdf='zathura'
alias ff='fastfetch'
alias open='xdg-open'
alias lt='e leetcode.nvim'
alias qr="zbarimg -q --raw"
# Functions, not aliases: an unset variable would leave the rest of the line to run locally.
function torus {
    local ssh_cmd
    ssh_cmd=$(_secret ___name)
    [ -n "$ssh_cmd" ] || {
        printf '%s\n' "Set ___name in ~/.config/secrets/env first." >&2
        return 2
    }
    $ssh_cmd "$@"
}
function rpi {
    local ssh_cmd
    ssh_cmd=$(_secret ___rel_ssh)
    [ -n "$ssh_cmd" ] || {
        printf '%s\n' "Set ___rel_ssh in ~/.config/secrets/env first." >&2
        return 2
    }
    $ssh_cmd "$@"
}

function rpi-raw {
    local target key port
    target=$(_secret RPI_SSH_TARGET)
    key=$(_secret RPI_SSH_KEY)
    port=$(_secret RPI_SSH_PORT)
    port=${port:-22}
    if [ -z "$target" ]; then
        printf '%s\n' "Set RPI_SSH_TARGET in ~/.config/secrets/env first." >&2
        return 2
    fi
    local -a ssh_args
    ssh_args=(-p "$port")
    [ -z "$key" ] || ssh_args+=(-i "$key")
    ssh "${ssh_args[@]}" "$target" "$@"
}
alias piwatch='tmux -L piwatch a -t piwatch'

# Termux runs tailscaled in userspace mode with its own socket, so the CLI (and ssh's
# ProxyCommand) must be pointed at it or every tailscale command fails.
_ts_sock=/data/data/com.termux/files/home/.tailscale/tailscaled.sock
# Test the directory, not the socket: services start in the background, so the first shell
# after a restart can run before tailscaled has created the socket.
if [ -d "${_ts_sock%/*}" ]; then
    tailscale() { command tailscale --socket="$_ts_sock" "$@"; }
    _ts_proxy="ProxyCommand=tailscale --socket=$_ts_sock nc %h %p"
else
    _ts_proxy="ProxyCommand=tailscale nc %h %p"
fi

# tssh [N|host|user@host] [command...]. With no host it lists the Tailscale machines to pick
# from by number or name; enter takes TSSH_PEER_<THIS HOST> from ~/.config/secrets/env.
# N picks line N of that list (sorted by name, this machine left out).
tssh() {
    local target=${1:-}
    shift || true

    local -a peers
    local line name os state ip host_os='' host_ip=''
    # one line per machine: name os online|offline ip
    mapfile -t peers < <(tailscale status --self=false 2>/dev/null |
        awk '$1 ~ /^(100\.|fd7a:)/ { print $2, $4, ($0 ~ /offline/ ? "offline" : "online"), $1 }')

    if [ -z "$target" ]; then
        local local_host map_name default choice i
        local_host=$(hostname | cut -d. -f1 | tr '[:lower:]' '[:upper:]' | sed 's/[^A-Z0-9_]/_/g')
        map_name="TSSH_PEER_${local_host}"
        default=$(_secret "$map_name")
        default=${default:-$(_secret TSSH_DEFAULT_TARGET)}
        if [ "${#peers[@]}" -eq 0 ] && [ -z "$default" ]; then
            printf 'Usage: tssh <host|user@host> [command...]\n' >&2
            return 2
        fi
        for i in "${!peers[@]}"; do
            read -r name os state ip <<<"${peers[i]}"
            printf '  %d  %-22s %-8s %s%s\n' $((i + 1)) "$name" "$os" "$state" \
                "$([ -n "$default" ] && { [ "${default#*@}" = "$name" ] || [ "${default#*@}" = "$ip" ]; } && echo '  ← enter')"
        done
        read -rp "connect to: " choice || return 1
        target=${choice:-$default}
        [ -n "$target" ] || return 1
    fi

    # A number is that line of the list, so `tssh 1` works without the prompt.
    if [[ $target =~ ^[0-9]+$ ]]; then
        if [ "$target" -lt 1 ] || [ "$target" -gt "${#peers[@]}" ]; then
            printf 'tssh: no machine %s; run tssh alone for the list\n' "$target" >&2
            return 2
        fi
        read -r target _ <<<"${peers[target - 1]}"
    fi

    for line in "${peers[@]}"; do
        read -r name os state ip <<<"$line"
        if [ "${target#*@}" = "$name" ] || [ "${target#*@}" = "$ip" ]; then
            host_os=$os
            host_ip=$ip
        fi
    done
    # Android can't run the Tailscale SSH server, so phones run Termux's sshd on 8022 (it ignores the user).
    if [ "$host_os" = android ]; then
        ssh -p 8022 -o StrictHostKeyChecking=accept-new -o "$_ts_proxy" "$host_ip" "$@"
        return
    fi
    local u
    u=$(_secret TSSH_USER)
    case "$target" in
        *@*) ;;
        *) target="${u:-${USER:-}}@$target" ;;
    esac
    # Plain ssh through `tailscale nc` reaches the same Tailscale SSH server and also works in userspace mode.
    ssh -o StrictHostKeyChecking=accept-new -o "$_ts_proxy" "$target" "$@"
}

# rsync starts its shell as `<shell> -l user host`, which `tailscale ssh` rejects, so use plain ssh
# through `tailscale nc`. A phone (android) has no Tailscale SSH server; Termux's sshd listens on 8022.
# Like tssh, a host given without user@ logs in as TSSH_USER.
_trsync() {
    local arg host port='' user='' u
    u=$(_secret TSSH_USER)
    for arg; do
        case $arg in
            -*) ;;
            *:*)
                host=${arg%%:*}
                [[ $host == *@* ]] || user=${u:-${USER:-}}
                host=${host#*@}
                if tailscale status --self=false 2>/dev/null |
                    awk -v h="$host" '($1 == h || $2 == h) && $4 == "android" { found = 1 } END { exit !found }'; then
                    port=8022
                fi
                ;;
        esac
    done
    # No -p unless android, so ~/.ssh/config can give a host its own port.
    rsync -ah --progress -e "ssh${port:+ -p $port}${user:+ -l $user} -o StrictHostKeyChecking=accept-new -o '$_ts_proxy'" "$@"
}

# Copy files between this computer and a Tailscale machine.
tcopy() {
    if [ "$#" -lt 2 ]; then
        printf 'Usage: tcopy <source> <destination>\n' >&2
        return 2
    fi

    _trsync "$@"
}

# Move files between this computer and a Tailscale machine.
tmove() {
    if [ "$#" -lt 2 ]; then
        printf 'Usage: tmove <source> <destination>\n' >&2
        return 2
    fi

    _trsync --remove-source-files "$@"
}

alias lh='du -sh *'
alias ls='ls --color=auto'
alias la='ls -A --color=auto'
alias ll='ls -lah --color=auto'
alias lhh='du -sh -- * .[!.]* 2>/dev/null'

alias sandbox='firejail --private=. bash'

# Obsolete
alias prolog="setsid swipl-win & disown"
alias rundockerdb='sudo docker start oracle-xe'

# Pretty display
if command -v dircolors >/dev/null 2>&1; then
    eval "$(dircolors -b)"
fi

_short_path() {
    local pwd="${PWD//[[:cntrl:]]/?}"
    if [[ "$pwd" == "$HOME"* ]]; then
        pwd="~${pwd#$HOME}"
    fi

    local max=40
    if [ "${#pwd}" -le "$max" ]; then
        printf '%s' "$pwd"
    else
        local start_len=16
        local end_len=$((max - start_len - 1))
        local start_part="${pwd:0:start_len}"
        local end_part="${pwd: -$end_len}"
        printf '%s…%s' "$start_part" "$end_part"
    fi
}

# command_not_found_handle runs in a subshell, so it hands the directory back through a file.
# mktemp, not a fixed name: /tmp doesn't exist for Termux, and on Linux a predictable name in /tmp
# lets another user pick where you cd.
_cnf_jump_file=$(mktemp "${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/bash-cnf-jump.XXXXXX" 2>/dev/null) || _cnf_jump_file=
trap '[ -n "$_cnf_jump_file" ] && rm -f -- "$_cnf_jump_file"' EXIT

_cnf_jump() {
    [ -s "$_cnf_jump_file" ] || return 0

    local dir
    dir=$(<"$_cnf_jump_file")
    : >"$_cnf_jump_file"
    builtin cd -- "$dir"
}

# OSC 7: tells tmux (here, or on the machine you ssh'd from) which host and dir this shell is in.
# OSC 2: titles the pane "bash" at the prompt, and the command line while one runs (PS0), so tmux names windows after it.
_osc7() { printf '\e]7;file://%s%s\a\e]2;bash\a' "$HOSTNAME" "${PWD//[[:cntrl:]]/?}"; }
_title_cmd() { local c; c=$(HISTTIMEFORMAT= history 1); c=${c#*[0-9]  }; printf '\e]2;%s\a' "${c//[[:cntrl:]]/ }"; }

# A program that dies without cleanup (a dropped ssh) leaves mouse reporting and focus events on; the shell then prints them.
_term_reset() { printf '\e[?1000l\e[?1002l\e[?1003l\e[?1004l\e[?1006l\e[?1015l'; }

PROMPT_COMMAND='_cnf_jump; _term_reset; _osc7'
PS0='$(_title_cmd)'

PS1='\[\e[1;37m\][\u@\h \[\e[90m\]$(_short_path)\[\e[0m\]\[\e[1;37m\]]\[\e[0m\]\$ '

export EDITOR=micro
export VISUAL=micro

# Keep less on the alternate screen (no -X) so mouse wheel scrolling works in bat, less, git, man and glow.
if command -v less >/dev/null 2>&1; then
    export PAGER="${PAGER:-less}"
    export LESS="${LESS:--R}"
    export GIT_PAGER="${GIT_PAGER:-less -RF}"
fi

# Zoxide
eval "$(zoxide init bash)" 2>/dev/null || true

command_not_found_handle() {
    local cmd="$1"

    case "$cmd" in
        */* | . | .. | ~*)
            printf 'bash: %s: command not found\n' "$cmd" >&2
            return 127
            ;;
    esac

    # Only a bare word typed at an interactive prompt is a jump; a missing command with arguments,
    # or one called from a script or function, must still fail.
    local dir
    [[ $- == *i* ]] && [ $# -eq 1 ] && [ -n "$_cnf_jump_file" ] && dir="$(zoxide query "$cmd" 2>/dev/null)" || {
        printf 'bash: %s: command not found\n' "$cmd" >&2
        return 127
    }

    printf '%s' "$dir" >"$_cnf_jump_file"
}

# zoxide's fuzzy jump only in an interactive shell, for one name that isn't a directory; scripts and
# agent shells get the real cd, which fails on a missing path. zoxide's prompt hook still records every directory.
cd() {
    if [[ $- == *i* ]] && [ $# -eq 1 ] && [ "$1" != - ] && [ ! -d "$1" ]; then
        z "$1"
    else
        builtin cd "$@"
    fi
}

shopt -s autocd

# Created by `pipx` on 2026-03-23 13:01:31
export PATH="$HOME/.local/bin:$PATH"
# Ollama skips integrated GPUs by default; the laptop has only one, and it beats the CPU (no effect without one).
export OLLAMA_IGPU_ENABLE=1
# Never run scripts straight from ~/syncthing (no PATH entry, no symlinks into it): on the phone
# it is Android shared storage, which any app with "All files access" can write, and Syncthing
# carries those edits to every machine. Copy a script into ~/.local/bin after reading it.
# ~/shared is different: a Syncthing folder only the PC and laptop share. Its scripts are linked into
# ~/.local/bin; this entry, after it, makes one added on the other machine usable before it is linked.
[ -d "$HOME/shared/bin" ] && export PATH="$PATH:$HOME/shared/bin"

export BUN_INSTALL="$HOME/.bun"
export PATH="$BUN_INSTALL/bin:$PATH"
[ -d "$HOME/.mistral/bin" ] && export PATH="$HOME/.mistral/bin:$PATH"
# Cursor copies only through xclip/wl-copy with a display set; cursor-clip sends its copy through tmux or OSC 52.
if command -v cursor-clip >/dev/null; then
    agent() { cursor-clip agent "$@"; }
    cursor-agent() { cursor-clip cursor-agent "$@"; }
fi
export MANPATH="$HOME/.local/share/man:${MANPATH:-}"

_dedupe_path() {
    local -a dirs
    local -A seen=()
    local dir out="" first=1

    IFS=: read -ra dirs <<<"${!1}:"
    for dir in "${dirs[@]}"; do
        [[ -n ${seen[x$dir]} ]] && continue
        seen[x$dir]=1
        if [[ $first -eq 1 ]]; then
            out="$dir"
            first=0
        else
            out+=":$dir"
        fi
    done

    printf -v "$1" '%s' "$out"
}

_dedupe_path PATH
_dedupe_path MANPATH

# tracker's completion script is static, so it's defined here rather than via
# `eval "$(tracker completion bash)"`, which starts Python and loads the synced
# tracker database (a pickle) every time a shell starts.
if command -v tracker >/dev/null 2>&1; then
    _tracker_complete() {
        local current="${COMP_WORDS[COMP_CWORD]}"

        mapfile -t COMPREPLY < <("${COMP_WORDS[0]}" completion words "${current}" 2>/dev/null)
    }
    complete -o default -F _tracker_complete tracker t
fi

# Where ~/.bashrc is a private copy of this file rather than a link to it (the phone: anything
# with storage access can write the synced one), bashrc-sync moves changes between the two.
if [ ! -L "$HOME/.bashrc" ] && [ -f "$sync/.bashrc" ] && command -v bashrc-sync >/dev/null 2>&1 &&
    ! cmp -s "$HOME/.bashrc" "$sync/.bashrc"; then
    printf 'bashrc: ~/.bashrc and the synced copy differ (bashrc-sync pull | push)\n' >&2
fi
command -v mistral >/dev/null 2>&1 && eval "$(mistral --completions bash)"
