#!/usr/bin/env bash
set -Eeuo pipefail

: "${SPRITE_TOKEN:?Missing deployment credential}"
archive=${1:?Missing archive}
release=${2:?Missing release ID}
[[ $release =~ ^[0-9a-f]{40}-[0-9]+-[0-9]+$ ]] || exit 64
sprite=ministry-of-useless-affairs
root=/home/sprite/mua
legacy=/home/sprite/ministry
target=$root/releases/$release
checksum=$(sha256sum "$archive" | cut -d' ' -f1)

remote() {
    flyctl sprites exec --no-port-forward -s "$sprite" -- "$@"
}

# Never unpack into the active release. Keep the existing durable SQLite directory.
flyctl sprites exec --no-port-forward --stdin -s "$sprite" -- bash -ec '
    set -o pipefail
    umask 077
    mkdir -p "$1/releases" "$1/backups"
    mkdir "$2"
    cd "$2"
    cat > bundle.tar.gz
    echo "$3  bundle.tar.gz" | sha256sum -c -
    tar xzf bundle.tar.gz
    rm bundle.tar.gz
    test -x UselessAffairs
    test -f "$4/runtime/data/ministry.sqlite"
    ln -s "$4/runtime" runtime
    test -L "$1/current" || ln -s "$4" "$1/current"
' -- "$root" "$target" "$checksum" "$legacy" < "$archive"

previous=$(remote readlink "$root/current")
[[ $previous == "$legacy" || $previous == "$root"/releases/* ]] || exit 1

activate() {
    local service_env=(--env VAPOR_ENV=production)
    if [[ -n ${PUBLIC_SITE_ORIGIN:-} ]]; then
        service_env+=(--env "PUBLIC_SITE_ORIGIN=$PUBLIC_SITE_ORIGIN")
    fi
    remote bash -ec '
        ln -s "$2" "$1/.next-$3"
        mv -Tf "$1/.next-$3" "$1/current"
    ' -- "$root" "$1" "$release" || return 1
    flyctl sprites services register -s "$sprite" http --port 8080 --cwd "$root/current" \
        "${service_env[@]}" --restart on-failure -- \
        "$root/current/UselessAffairs" serve --hostname 0.0.0.0 --port 8080 || return 1
    remote bash -ec '
        base=http://127.0.0.1:8080
        check_pages() {
            # During rollback the previous binary may still serve the register at /.
            local home
            home=$(curl -fsS --max-time 3 "$base/") || return 1
            if [[ $home == *"<h1>The Ministry</h1>"* ]]; then
                curl -fsS --max-time 3 "$base/decrees" | grep -q "<h1>Register of Decrees</h1>" || return 1
            elif [[ $1 != "$2" || $home != *"<h1>Register of Decrees</h1>"* ]]; then
                return 1
            fi
            curl -fsS --max-time 3 "$base/consultations" -o /dev/null
        }
        for attempt in {1..30}; do
            if check_pages "$1" "$2"; then
                exit 0
            fi
            sleep 1
        done
        exit 1
    ' -- "$1" "$previous"
}

rollback() {
    trap - ERR
    echo "Deployment failed. Restoring the previous application release." >&2
    # Never replace live data automatically. A newer write may already exist.
    activate "$previous" || echo "Service recovery requires operator attention." >&2
    exit 1
}

trap rollback ERR
flyctl sprites services stop -s "$sprite" http
remote bash -ec '
    cd "$1"
    umask 077
    db=runtime/data/ministry.sqlite
    sqlite3 "$db" ".timeout 10000" ".backup $2/backups/$3.sqlite"
    test "$(sqlite3 "$2/backups/$3.sqlite" "PRAGMA quick_check")" = ok
    # Migration output can contain database details. Keep it off public CI logs.
    VAPOR_ENV=production ./UselessAffairs migrate --yes > migration.log 2>&1
' -- "$target" "$root" "$release"
activate "$target"
trap - ERR
echo "HTTP service verified over loopback for $release."

# Only prune CI-owned releases. Keep both live versions and the five newest backups.
remote bash -ec '
    cd "$1"
    for dir in releases/*; do
        [[ $dir =~ ^releases/[0-9a-f]{40}-[0-9]+-[0-9]+$ ]] || continue
        [[ "$1/$dir" == "$2" || "$1/$dir" == "$3" ]] && continue
        rm -rf -- "$dir"
    done
    find backups -maxdepth 1 -type f -name "*.sqlite" -printf "%T@ %p\n" |
        sort -nr | tail -n +6 | cut -d" " -f2- |
        while read -r file; do
            if [[ $file =~ ^backups/[0-9a-f]{40}-[0-9]+-[0-9]+\.sqlite$ ]]; then rm -- "$file"; fi
        done
' -- "$root" "$target" "$previous"
