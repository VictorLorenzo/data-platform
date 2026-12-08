REGISTRY ?= ghcr.io/victorlorenzo
NAMESPACE = lakehouse

# --- Cluster deploy -----------------------------------------------------------

namespace:
	kubectl apply -f 00-namespace.yaml

# Real secrets are NOT applied from a manifest — run ./create-secrets.sh
# (10-secrets.example.yaml is a placeholder-only reference, see its header).
secrets:
	./create-secrets.sh

apply: namespace
	kubectl apply -f 20-configmap-trino.yaml
	kubectl apply -f 30-postgres-uc.yaml
	kubectl apply -f 31-unity-catalog.yaml
	kubectl apply -f 32-trino.yaml
	kubectl apply -f 34-postgres-backup-cronjob.yaml
	@echo "postgres-uc + unity-catalog + trino applied. Run 'make init' once unity-catalog is Ready."

# One-shot catalog bootstrap (idempotent, safe to rerun).
init:
	kubectl delete job/uc-init -n $(NAMESPACE) --ignore-not-found
	kubectl apply -f 33-uc-init-job.yaml
	kubectl wait --for=condition=complete job/uc-init -n $(NAMESPACE) --timeout=120s

delete:
	kubectl delete -f 34-postgres-backup-cronjob.yaml --ignore-not-found
	kubectl delete -f 33-uc-init-job.yaml --ignore-not-found
	kubectl delete -f 32-trino.yaml --ignore-not-found
	kubectl delete -f 31-unity-catalog.yaml --ignore-not-found
	kubectl delete -f 30-postgres-uc.yaml --ignore-not-found
	kubectl delete -f 20-configmap-trino.yaml --ignore-not-found

status:
	kubectl get all -n $(NAMESPACE)
	@echo ""
	kubectl top pods -n $(NAMESPACE) 2>/dev/null || echo "(metrics-server not ready yet)"

# make logs SERVICE=trino
logs:
	kubectl logs -n $(NAMESPACE) deploy/$(SERVICE) -f --tail=100

# make console SERVICE=trino
console:
	kubectl exec -it -n $(NAMESPACE) deploy/$(SERVICE) -- sh

# make restart SERVICE=trino
restart:
	kubectl rollout restart -n $(NAMESPACE) deploy/$(SERVICE)

# --- Image build & push (new step vs. local docker-compose workflow: k3s can't
# reach the dev machine's local Docker image cache, so custom images must be
# pushed to a registry the VM can pull from) -----------------------------------

build-push: build-push-trino build-push-unity-catalog

build-push-trino:
	docker build -t $(REGISTRY)/data-platform-trino:460 ../trino/docker/trino
	docker push $(REGISTRY)/data-platform-trino:460

build-push-unity-catalog:
	docker build -t $(REGISTRY)/data-platform-unity-catalog:v0.5.0-r2patch ../unity-catalog/docker
	docker push $(REGISTRY)/data-platform-unity-catalog:v0.5.0-r2patch

# --- Local testing (k3d) --------------------------------------------------
# Validates the manifests deploy and function correctly before ever touching
# a real cloud VM: real k3s underneath (not a mock), same local-path
# StorageClass, same NodePorts. --servers-memory caps the node container at
# 8G to approximate the Hetzner box, but this host has far more headroom to
# absorb spikes than the eventual VM will — it won't catch every real-world
# OOM edge case, only gross oversizing.
K3D_CLUSTER = lakehouse-test

k3d-up:
	k3d cluster create $(K3D_CLUSTER) \
	  --servers 1 --agents 0 \
	  --servers-memory 8G \
	  -p "30080:30080@server:0" \
	  -p "30087:30087@server:0" \
	  --k3s-arg "--disable=traefik@server:0" \
	  --k3s-arg "--disable=servicelb@server:0"
	kubectl config use-context k3d-$(K3D_CLUSTER)

k3d-down:
	k3d cluster delete $(K3D_CLUSTER)

# Builds both images and imports them straight into the k3d node's local
# image store instead of pushing to ghcr.io — k3d nodes can't reach your
# local Docker build cache any more than a real cloud VM can, but images can
# be injected directly via `k3d image import`. Same tags as build-push, so
# the Deployments' `image:` fields need no changes to test locally.
build-import:
	docker build -t ghcr.io/victorlorenzo/data-platform-trino:460 ../trino/docker/trino
	docker build -t ghcr.io/victorlorenzo/data-platform-unity-catalog:v0.5.0-r2patch ../unity-catalog/docker
	k3d image import \
	  ghcr.io/victorlorenzo/data-platform-trino:460 \
	  ghcr.io/victorlorenzo/data-platform-unity-catalog:v0.5.0-r2patch \
	  -c $(K3D_CLUSTER)
