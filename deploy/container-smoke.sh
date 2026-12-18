#!/usr/bin/env bash
set -euo pipefail

: "${BASE_SHA:?Se necesita el commit base}"
base_dir=$(mktemp -d)
url=http://127.0.0.1:8080
container=culturinfo-smoke
cleanup() {
  local status=$?
  if (( status != 0 )); then docker logs --tail 200 "$container" || true; fi
  docker rm -f "$container" >/dev/null 2>&1 || true
  docker volume rm culturinfo-smoke-db culturinfo-smoke-html culturinfo-smoke-backups >/dev/null 2>&1 || true
  rm -rf -- "$base_dir"
}
trap cleanup EXIT

git archive "$BASE_SHA" | tar -x -C "$base_dir"
docker build --pull -t culturinfo:test-before "$base_dir"
docker build --pull -t culturinfo:test-after .

start() {
  docker run -d --name "$container" -p 127.0.0.1:8080:80 \
    --mount type=volume,src=culturinfo-smoke-db,dst=/var/lib/mysql \
    --mount type=volume,src=culturinfo-smoke-html,dst=/var/www/html \
    --mount type=volume,src=culturinfo-smoke-backups,dst=/backups \
    -e CULTURINFO_BACKUPS_ENABLED=true -e "WP_SITEURL=$url" \
    -e MARIADB_PASSWORD=SmokeOnlyMariaDB2026 -e WP_ADMIN_PASSWORD=SmokeOnlyWordPress2026 \
    -e WP_ADMIN_EMAIL=admin@example.invalid -e 'WP_TITLE=Culturinfo Smoke' "$1"
  for i in {1..150}; do
    if curl -fsS --max-time 3 "$url/" -o "$base_dir/home.html"; then
      grep -Fq 'Culturinfo Smoke' "$base_dir/home.html"
      curl -fsS --max-time 5 "$url/wp-login.php" -o "$base_dir/login.html"
      grep -Fq 'id="loginform"' "$base_dir/login.html"
      return
    fi
    [[ $(docker inspect -f '{{.State.Running}}' "$container") == true ]] || return 1
    sleep 2
  done
  return 1
}

wp() { docker exec "$container" wp --path=/var/www/html --allow-root "$@"; }
start culturinfo:test-before
post_id=$(wp post create --post_title='Artículo de migración' --post_status=publish --porcelain)
docker stop -t 30 "$container"
docker rm "$container"

start culturinfo:test-after
[[ $(wp core version) == '7.2' ]]
[[ $(docker exec "$container" php -r 'echo PHP_VERSION;') == '8.3.38' ]]
[[ $(wp post get "$post_id" --field=post_status) == publish ]]
docker exec "$container" bash -ec 'find /backups -name database.sql.gz -size +0c -print -quit | grep -q .'
