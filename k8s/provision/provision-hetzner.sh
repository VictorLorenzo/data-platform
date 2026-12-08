#!/usr/bin/env bash
# Creates the Hetzner CX33 VM for Phase 1 (Trino + Unity Catalog on k3s). Run
# this yourself with your own Hetzner API token — same "I write the script,
# you run it with your own credentials" pattern as r2/create-buckets.sh.
#
# Prereqs:
#   - hcloud CLI installed: https://github.com/hetznercloud/cli
#   - Authenticated context: `hcloud context create lakehouse` (prompts for a
#     Hetzner API token — dashboard > Security > API Tokens > Generate, Read+Write)
#   - An SSH key pair (ssh-keygen -t ed25519 if you don't have one)
set -euo pipefail
cd "$(dirname "$0")"

SSH_KEY_PATH="${SSH_KEY_PATH:-$HOME/.ssh/id_ed25519.pub}"
SERVER_NAME="${SERVER_NAME:-lakehouse-vm}"
SERVER_TYPE="${SERVER_TYPE:-cx33}"   # 4 vCPU / 8GB RAM / 80GB disk, ~EUR7/mo
LOCATION="${LOCATION:-nbg1}"          # Nuremberg; `hcloud location list` for others
IMAGE="${IMAGE:-ubuntu-24.04}"

if [ ! -f "$SSH_KEY_PATH" ]; then
  echo "SSH public key not found at $SSH_KEY_PATH." >&2
  echo "Set SSH_KEY_PATH or generate one first: ssh-keygen -t ed25519" >&2
  exit 1
fi

# Bake the real public key into a throwaway copy of cloud-init.yaml — the
# checked-in file keeps a placeholder, never overwritten with a real key.
TMP_CLOUD_INIT="$(mktemp)"
trap 'rm -f "$TMP_CLOUD_INIT"' EXIT
PUBKEY="$(cat "$SSH_KEY_PATH")"
sed "s#<REPLACE_WITH_YOUR_SSH_PUBLIC_KEY>#$PUBKEY#" cloud-init.yaml > "$TMP_CLOUD_INIT"

KEY_NAME="lakehouse-vm-key"
hcloud ssh-key create --name "$KEY_NAME" --public-key-from-file "$SSH_KEY_PATH" 2>/dev/null \
  || echo "SSH key '$KEY_NAME' already registered with Hetzner, reusing."

echo "Creating $SERVER_NAME ($SERVER_TYPE, $LOCATION, $IMAGE)..."
hcloud server create \
  --name "$SERVER_NAME" \
  --type "$SERVER_TYPE" \
  --location "$LOCATION" \
  --image "$IMAGE" \
  --ssh-key "$KEY_NAME" \
  --user-data-from-file "$TMP_CLOUD_INIT"

echo ""
echo "Done. Once boot completes (~1-2 min):"
echo "  ssh deploy@\$(hcloud server ip $SERVER_NAME)"
echo "  tailscale up --ssh --hostname=$SERVER_NAME"
echo "  sudo cat /etc/rancher/k3s/k3s.yaml   # fetch for local kubectl access"
echo ""
echo "See k8s/provision/README.md for the full post-boot checklist."
