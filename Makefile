CLUSTER_CONFIG := infra/k3d/cluster.yaml
OVERLAY := deploy/overlays/local
CNPG_CHART_VERSION := 0.29.1
ARGOCD_CHART_VERSION := 10.18.0
AKS_RESOURCE_GROUP := rg-frontdesk-dev
AKS_CLUSTER := aks-frontdesk-dev
AKS_KUBECONFIG := $(HOME)/.kube/aks-frontdesk

.PHONY: up down aks-up test lint telegram-secret heartbeat-secret

# CloudNativePG is installed before Argo CD because the database Cluster kind exists only after its CRDs.
# The root app hands everything else to Argo CD, which applies the app in sync-wave order.
# The Grafana admin password is generated on the cluster so that it never enters Git.
up:
	k3d cluster create --config $(CLUSTER_CONFIG)
	helm repo add cnpg https://cloudnative-pg.github.io/charts --force-update
	helm upgrade --install cnpg cnpg/cloudnative-pg --version $(CNPG_CHART_VERSION) --namespace cnpg-system --create-namespace --wait
	helm repo add argo https://argoproj.github.io/argo-helm --force-update
	helm upgrade --install argocd argo/argo-cd --version $(ARGOCD_CHART_VERSION) --namespace argocd --create-namespace -f platform/argocd/values.yaml --wait --timeout 10m
	kubectl create namespace monitoring
	kubectl create secret generic grafana-admin --namespace monitoring --from-literal=admin-user=admin --from-literal=admin-password="$$(openssl rand -base64 24)"
	kubectl apply -f platform/argocd/root.yaml

down:
	k3d cluster delete frontdesk

# The cluster comes from the Terraform pipeline (layer aks); this is the same bootstrap as up (ADR-0012).
# Every command runs with the AKS kubeconfig file, so this target cannot reach the local cluster.
aks-up: export KUBECONFIG := $(AKS_KUBECONFIG)
aks-up:
	az aks get-credentials --resource-group $(AKS_RESOURCE_GROUP) --name $(AKS_CLUSTER) --file $(AKS_KUBECONFIG) --overwrite-existing
	kubelogin convert-kubeconfig --login azurecli --kubeconfig $(AKS_KUBECONFIG)
	helm repo add cnpg https://cloudnative-pg.github.io/charts --force-update
	helm upgrade --install cnpg cnpg/cloudnative-pg --version $(CNPG_CHART_VERSION) --namespace cnpg-system --create-namespace --wait
	helm repo add argo https://argoproj.github.io/argo-helm --force-update
	helm upgrade --install argocd argo/argo-cd --version $(ARGOCD_CHART_VERSION) --namespace argocd --create-namespace -f platform/argocd/values.yaml -f platform/argocd/values-aks.yaml --wait --timeout 10m
	kubectl create namespace monitoring
	kubectl create secret generic grafana-admin --namespace monitoring --from-literal=admin-user=admin --from-literal=admin-password="$$(openssl rand -base64 24)"
	kubectl create namespace frontdesk
	sed "s/API_SERVER_IP/$$(kubectl get endpointslice kubernetes --namespace default -o jsonpath='{.endpoints[0].addresses[0]}')/" infra/aks/apiserver-networkpolicy.yaml | kubectl apply -f -
	kubectl apply -f platform/argocd/root-aks.yaml

# The bot token is read without echo, so it reaches neither Git nor the shell history.
telegram-secret:
	@printf "Telegram bot token: "; stty -echo; read token; stty echo; echo; \
	kubectl create secret generic alertmanager-telegram --namespace monitoring --from-literal=bot-token="$$token"

heartbeat-secret:
	@printf "Heartbeat ping URL: "; stty -echo; read url; stty echo; echo; \
	kubectl create secret generic alertmanager-heartbeat --namespace monitoring --from-literal=url="$$url"

test:
	cd app && .venv/bin/pytest

lint:
	cd app && .venv/bin/ruff check . && .venv/bin/ruff format --check .
	kubectl kustomize $(OVERLAY) > /dev/null
