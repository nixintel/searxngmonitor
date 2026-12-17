#!/usr/bin/env bash
# Creates .env: asks for the login username and password, and generates every other secret.
# Usage: ./setup.sh   (run from the searxngmonitor folder)
set -eu

cd "$(dirname "$0")"

EXAMPLE=.env.example
TARGET=.env

if [ ! -f "$EXAMPLE" ]; then
    echo "Error: $EXAMPLE not found. Run this script from the searxngmonitor folder." >&2
    exit 1
fi

# Random string of letters and digits (safe in .env without quoting).
random_string() {
    LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c "$1"
}

# Read KEY's value from a .env file (empty if missing).
get_value() {
    grep -E "^$1=" "$2" 2>/dev/null | head -n 1 | cut -d= -f2- | tr -d '\r' || true
}

# Letters, digits and . _ - @ + only, up to 150 characters (Django's username rules).
valid_username() {
    case "$1" in
        ""|*[!A-Za-z0-9._@+-]*) return 1 ;;
    esac
    [ "${#1}" -le 150 ]
}

# Quote a value for .env if it has characters Docker Compose would interpret.
env_quote() {
    case "$1" in
        *[!A-Za-z0-9_.@%+=:,/-]*) printf "'%s'" "$1" ;;
        *) printf '%s' "$1" ;;
    esac
}

# ---- Existing .env?
EXISTING_PG_PASSWORD=""
DEFAULT_USER=admin
if [ -f "$TARGET" ]; then
    echo "A .env file already exists."
    printf "Overwrite it? A backup will be kept. [y/N]: "
    read -r answer
    case "$answer" in
        [yY]|[yY][eE][sS]) ;;
        *) echo "Nothing changed."; exit 0 ;;
    esac
    EXISTING_PG_PASSWORD=$(get_value POSTGRES_PASSWORD "$TARGET")
    EXISTING_USER=$(get_value ADMIN_USER "$TARGET")
    if valid_username "$EXISTING_USER"; then DEFAULT_USER=$EXISTING_USER; fi
    BACKUP="$TARGET.bak.$(date +%Y%m%d-%H%M%S)"
    cp "$TARGET" "$BACKUP"
    echo "Backed up the old file to $BACKUP"
fi

# ---- Admin username
echo
echo "Choose the username you will log in to the app with."
while :; do
    printf "Admin username [%s]: " "$DEFAULT_USER"
    read -r ADMIN_USER
    ADMIN_USER=${ADMIN_USER:-$DEFAULT_USER}
    if valid_username "$ADMIN_USER"; then break; fi
    echo "Use only letters, digits and . _ - @ + (no spaces, at most 150 characters)."
done

# ---- Admin password
echo
echo "Choose the password for $ADMIN_USER."
echo "Press Enter without typing anything to generate a random one."
ADMIN_PASSWORD=""
GENERATED_ADMIN=false
while :; do
    printf "Admin password: "
    read -r -s pw1
    echo
    if [ -z "$pw1" ]; then
        ADMIN_PASSWORD=$(random_string 20)
        GENERATED_ADMIN=true
        break
    fi
    if [ "${#pw1}" -lt 8 ]; then
        echo "Use at least 8 characters."; continue
    fi
    case "$pw1" in
        *[[:space:]]*|*\'*) echo "Don't use spaces or single quotes (')."; continue ;;
    esac
    if [ "$pw1" = "change-me" ]; then
        echo "Pick something other than change-me."; continue
    fi
    printf "Type it again: "
    read -r -s pw2
    echo
    if [ "$pw1" != "$pw2" ]; then
        echo "The passwords don't match. Try again."; continue
    fi
    ADMIN_PASSWORD=$pw1
    break
done

# ---- Database password: keep the existing one, so a database that's already been created still works.
if [ -n "$EXISTING_PG_PASSWORD" ] && [ "$EXISTING_PG_PASSWORD" != "change-me" ]; then
    POSTGRES_PASSWORD=$EXISTING_PG_PASSWORD
    PG_NOTE="kept from your old .env"
else
    POSTGRES_PASSWORD=$(random_string 32)
    PG_NOTE="generated"
fi

DJANGO_SECRET_KEY=$(random_string 50)
SEARXNG_SECRET=$(random_string 48)

# ---- Write .env: replace each KEY= line, keep everything else from the example.
export ADMIN_USER_V="$ADMIN_USER"
export ADMIN_PASSWORD_V="$(env_quote "$ADMIN_PASSWORD")"
export POSTGRES_PASSWORD_V="$POSTGRES_PASSWORD"
export DJANGO_SECRET_KEY_V="$DJANGO_SECRET_KEY"
export SEARXNG_SECRET_V="$SEARXNG_SECRET"

TMP="$TARGET.tmp.$$"
awk '
    /^ADMIN_USER=/        { print "ADMIN_USER="        ENVIRON["ADMIN_USER_V"];        next }
    /^ADMIN_PASSWORD=/    { print "ADMIN_PASSWORD="    ENVIRON["ADMIN_PASSWORD_V"];    next }
    /^POSTGRES_PASSWORD=/ { print "POSTGRES_PASSWORD=" ENVIRON["POSTGRES_PASSWORD_V"]; next }
    /^DJANGO_SECRET_KEY=/ { print "DJANGO_SECRET_KEY=" ENVIRON["DJANGO_SECRET_KEY_V"]; next }
    /^SEARXNG_SECRET=/    { print "SEARXNG_SECRET="    ENVIRON["SEARXNG_SECRET_V"];    next }
    { sub(/\r$/, ""); print }
' "$EXAMPLE" >"$TMP"
mv "$TMP" "$TARGET"
chmod 600 "$TARGET" 2>/dev/null || true

# ---- Summary
echo
echo "Created .env"
echo "  Login user:        $ADMIN_USER"
if [ "$GENERATED_ADMIN" = true ]; then
    echo "  Login password:    $ADMIN_PASSWORD   (generated - write it down)"
else
    echo "  Login password:    the one you typed"
fi
echo "  Database password: $PG_NOTE"
echo "  Django and SearXNG secrets: generated"
echo
echo "You can see or change the login password later in .env (ADMIN_PASSWORD)."
echo "Next step: docker compose up -d --build"
