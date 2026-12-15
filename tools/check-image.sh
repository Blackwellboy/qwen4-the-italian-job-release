#!/usr/bin/env bash
set -euo pipefail
id=$(docker image inspect --format '{{.Id}}' "$1")
case "$id" in
sha256:b20a53a612d55298b1c4fe27af64c9e41216928120adce6166129fbd0cfb56a2|sha256:63a160daa7b2c7eac713d2097c6d84d52d4ccf9a935788acdd610a563d39d286) ;;
*) echo "Unrecognized runtime image $id"; exit 1;;
esac
hash=$(docker image inspect -f '{{json .RootFS.Layers}} {{json .Config}}' "$id" | sha256sum)
[[ "${hash%% *}" == eb8bc8233706d7f2ec3c2650fe71b5f674d70d97c5a7f37db45e30baaba3a768 ]] || { echo "Runtime fingerprint differs"; exit 1; }
