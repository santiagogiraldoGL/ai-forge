#!/bin/sh
# Installs a pinned Hugo (standard build, statically linked) for the Gitea Actions host runner and
# prints the directory that holds the `hugo` binary. The runner is Alpine busybox: no node, no
# Docker, and the glibc "extended" build does not run there, so the standard build is used.
# The archive is verified against the release's published checksums before it is unpacked, and the
# result is cached under $HOME (the runner keeps $HOME on a persistent volume).
set -eu

version="${HUGO_VERSION:-0.147.9}"
case "$(uname -m)" in
  aarch64|arm64) arch="arm64" ;;
  x86_64|amd64)  arch="amd64" ;;
  *) echo "install-hugo: unsupported architecture $(uname -m)" >&2; exit 1 ;;
esac

install_dir="${HOME:-/tmp}/.cache/forge-hugo/${version}-${arch}"
if [ -x "${install_dir}/hugo" ]; then
  printf '%s\n' "$install_dir"
  exit 0
fi

archive="hugo_${version}_linux-${arch}.tar.gz"
checksums="hugo_${version}_checksums.txt"
base_url="https://github.com/gohugoio/hugo/releases/download/v${version}"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

wget -q -O "${work_dir}/${archive}" "${base_url}/${archive}"
wget -q -O "${work_dir}/${checksums}" "${base_url}/${checksums}"
( cd "$work_dir" && grep " ${archive}\$" "$checksums" | sha256sum -c - >&2 )

mkdir -p "$install_dir"
tar -xzf "${work_dir}/${archive}" -C "$install_dir" hugo
printf '%s\n' "$install_dir"
