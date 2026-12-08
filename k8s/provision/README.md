# VM provisioning

One-time setup of the cloud VM that Phase 1's k3s cluster runs on. You run
this yourself with your own cloud credentials — nothing here touches any
account/API on your behalf automatically.

## Option A: Hetzner Cloud (recommended)

CX33 — 4 vCPU / 8GB RAM / 80GB disk, ~€6.49/mo (€6.99/mo with IPv4 — Hetzner's
newer plans don't bundle a public IPv4 by default). Best price/performance for
the 8GB budget, well under a $20/mo limit.

```sh
# Install hcloud CLI: https://github.com/hetznercloud/cli
hcloud context create lakehouse   # prompts for a Hetzner API token
                                    # (dashboard > Security > API Tokens > Generate, Read+Write)

cd k8s/provision
./provision-hetzner.sh
```

Or manually via the Hetzner Cloud console: create a CX33 server, Ubuntu 24.04,
paste your SSH public key, and paste the contents of `cloud-init.yaml`
(with `<REPLACE_WITH_YOUR_SSH_PUBLIC_KEY>` filled in) into the "Cloud config"
field under Advanced options.

## Option B: DigitalOcean (simpler docs, ~2x the price)

Create an 8GB Basic droplet, Ubuntu 24.04, paste `cloud-init.yaml` (key filled
in) into the "User data" field.

## Option C: Oracle Cloud Always-Free ARM (zero cost — verify first)

24GB RAM / 4 OCPU, genuinely free. **Do not use until you've confirmed arm64
compatibility**: `docker manifest inspect trinodb/trino:460` for Trino, and a
throwaway `docker buildx build --platform linux/arm64 ...` of
`unity-catalog/docker/Dockerfile` for Unity Catalog's custom image (its two
Java patches are architecture-portable in principle, but the base image and
build toolchain need to actually support arm64 — don't assume).

## Post-boot checklist (any provider)

1. SSH in as the `deploy` user cloud-init created: `ssh deploy@<vm-ip>`.
2. Join your tailnet — deliberately not automated in cloud-init (an authkey
   embedded in user-data is readable in the provider's own console/API logs):
   ```sh
   tailscale up --ssh --hostname=lakehouse-vm
   ```
   Confirm from your dev machine: `tailscale status` should list `lakehouse-vm`.
3. Fetch kubeconfig for local `kubectl` access (optional, ops convenience only
   — not required for the cluster to function):
   ```sh
   ssh deploy@<vm-ip> sudo cat /etc/rancher/k3s/k3s.yaml
   ```
   Save locally, replace `server: https://127.0.0.1:6443` with
   `https://<vm's-tailscale-ip-or-magicdns-name>:6443`.
4. Verify k3s came up clean: `kubectl get nodes` should show `lakehouse-vm`
   `Ready`. `kubectl get pods -A` should show only `coredns`,
   `local-path-provisioner`, `metrics-server` in `kube-system` (Traefik and
   ServiceLB were disabled at install — if you see `traefik` pods, the
   `--disable` flags didn't take, check `/var/lib/rancher/k3s/server/manifests/`
   for a stray HelmChart resource).
5. Continue with `k8s/README.md`'s Deploy section.
