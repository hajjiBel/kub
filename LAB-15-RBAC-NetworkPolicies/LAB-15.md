<h1 align="center">LAB 15 — Sécuriser le cluster : RBAC et NetworkPolicies</h1>

<p align="center"><em>Qui peut faire quoi sur l'API ? Qui peut parler à qui sur le réseau ? Deux questions, deux mécanismes, et le principe du moindre privilège.</em></p>

## Objectifs

À la fin de ce lab, vous saurez :

- lire qui vous êtes pour l'API et ce que vous avez le droit de faire ;
- donner des droits minimaux à un compte de service (Role, RoleBinding) ;
- créer un utilisateur par certificat et lui attribuer un rôle ;
- isoler des Pods sur le réseau avec des NetworkPolicies.

---

## 1. Mise en situation

Le cluster va accueillir l'équipe `dev`. Alice doit pouvoir **lire** les Pods de son namespace, sans rien modifier. Une application de supervision doit lister les Pods. Enfin, la base de données ne doit être joignable **que** par l'API.

---

## 2. Notions théoriques

### 2.1 Authentification et autorisation

Chaque requête vers l'API traverse deux contrôles. L'**authentification** répond à « qui êtes-vous ? » : par un certificat client (son `CN` donne le nom, son `O` le groupe), ou par le jeton d'un **ServiceAccount** pour les programmes qui tournent dans le cluster. L'**autorisation** répond à « avez-vous le droit ? » : c'est le rôle du **RBAC**.

![Le RBAC relie un sujet à un rôle par une liaison](img/lab15-fig1.svg)

Le RBAC fonctionne par **liste blanche** : tout ce qui n'est pas explicitement accordé est refusé. On accorde le **minimum nécessaire** (moindre privilège), de préférence par namespace.

### 2.2 Les NetworkPolicies

Par défaut, le réseau des Pods est **entièrement ouvert** : tout Pod joint tout Pod, tous namespaces confondus (LAB 04). Une **NetworkPolicy** sélectionne des Pods et déclare le trafic qu'ils **acceptent** (`ingress`) ou **émettent** (`egress`). Dès qu'un Pod est visé par une policy, tout ce qui n'y est pas autorisé est refusé.

![Seul le Pod api est autorisé à joindre la base](img/lab15-fig2.svg)

| Élément | Rôle |
|---|---|
| `podSelector` (racine) | Les Pods protégés par la policy |
| `from` / `to` | Les sources ou destinations autorisées (`podSelector`, `namespaceSelector`, `ipBlock`) |
| `ports` | Les ports autorisés |

Le CNI doit appliquer les policies : c'est pourquoi le cluster a été démarré avec `--cni=calico` au LAB 02.

---

## 3. Énoncé

Dans un namespace dédié `lab15` :

1. Vérifiez votre identité auprès de l'API et vos droits.
2. Créez un compte de service `supervision` qui peut seulement lire les Pods du namespace, et vérifiez ses droits depuis un Pod.
3. Créez l'utilisatrice `alice` par un certificat signé par le cluster et donnez au groupe `dev` le rôle `view`.
4. Isolez la base de données sur le réseau : seul le Pod `api` doit pouvoir la joindre.

---

## 4. Réalisation pas à pas

### Étape 1 — Votre identité

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl create namespace lab15
kubectl config set-context --current --namespace=lab15
mkdir -p ~/lab15 && cd ~/lab15
kubectl auth whoami
kubectl auth can-i '*' '*' --all-namespaces
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
ATTRIBUTE                                           VALUE
Username                                            minikube-user
Groups                                              [system:masters system:authenticated]
yes
```

Vous êtes administrateur : tous les droits. Personne d'autre ne doit l'être.

| Objet RBAC | Rôle | Portée |
|---|---|---|
| `Role` / `ClusterRole` | Liste de droits : verbes × ressources | Namespace / cluster |
| `RoleBinding` / `ClusterRoleBinding` | Attribue un rôle à un sujet | Namespace / cluster |
| Sujet | `User`, `Group` ou `ServiceAccount` |  |

### Étape 2 — Un compte de service en lecture seule

$\color{#8250df}{\textsf{Fichier}}$ [`rbac-lecteur.yaml`](manifestes/rbac-lecteur.yaml)

```yaml
apiVersion: v1
kind: ServiceAccount                # identité d'un Pod auprès de l'API Kubernetes
metadata:
  name: supervision
---
apiVersion: rbac.authorization.k8s.io/v1   # groupe d'API RBAC
kind: Role                          # permissions limitées à un namespace
metadata:
  name: lecteur-pods
rules:                              # au niveau racine (pas de spec) : liste des permissions
  - apiGroups: [""]                 # "" = groupe core (pods, services…)
    resources: ["pods", "pods/log"] # ressources visées (pods/log = sous-ressource)
    verbs: ["get", "list", "watch"] # actions autorisées : lecture seule
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding                   # attribue un Role à des sujets
metadata:
  name: supervision-lit-pods
subjects:                           # qui reçoit les droits
  - kind: ServiceAccount
    name: supervision
    namespace: lab15                # namespace du sujet, obligatoire pour un ServiceAccount
roleRef:                            # Role attribué (non modifiable après création)
  kind: Role
  name: lecteur-pods
  apiGroup: rbac.authorization.k8s.io   # groupe d'API du Role référencé
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f rbac-lecteur.yaml
SA=system:serviceaccount:lab15:supervision
kubectl auth can-i list pods --as=$SA
kubectl auth can-i delete pods --as=$SA
kubectl auth can-i list pods --as=$SA -n default
kubectl auth can-i --list --as=$SA | head -5
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
yes
no
no
Resources       Non-Resource URLs   Resource Names   Verbs
pods/log        []                  []               [get list watch]
pods            []                  []               [get list watch]
```

Vérifiez depuis un Pod qui utilise ce compte :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl run web --image=nginx:1.28-alpine
kubectl run sonde --image=registry.k8s.io/kubectl:v1.36.0 --overrides='{"spec":{"serviceAccountName":"supervision"}}' \
  --rm -it --restart=Never -- get pods
kubectl run sonde --image=registry.k8s.io/kubectl:v1.36.0 --overrides='{"spec":{"serviceAccountName":"supervision"}}' \
  --rm -it --restart=Never -- delete pod web
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME    READY   STATUS    RESTARTS   AGE
web     1/1     Running   0          15s
Error from server (Forbidden): pods "web" is forbidden: User "system:serviceaccount:lab15:supervision" cannot delete resource "pods" in API group "" in the namespace "lab15"
```

> **Info** — Chaque Pod reçoit le jeton de son ServiceAccount dans `/var/run/secrets/kubernetes.io/serviceaccount/`. Sans `serviceAccountName`, c'est le compte `default` du namespace, qui n'a aucun droit.

### Étape 3 — Un utilisateur par certificat

Kubernetes n'a pas de base d'utilisateurs : un utilisateur est **un certificat signé par l'autorité du cluster**, dont le `CN` donne le nom et le `O` le groupe.

$\color{#0969da}{\textsf{Commandes}}$

```bash
openssl genrsa -out alice.key 2048
openssl req -new -key alice.key -out alice.csr -subj "/CN=alice/O=dev"
cat <<EOF | kubectl apply -f -
apiVersion: certificates.k8s.io/v1
kind: CertificateSigningRequest
metadata:
  name: alice
spec:
  request: $(base64 -w0 alice.csr)
  signerName: kubernetes.io/kube-apiserver-client
  expirationSeconds: 604800
  usages: ["client auth"]
EOF
kubectl certificate approve alice
kubectl get csr alice -o jsonpath='{.status.certificate}' | base64 -d > alice.crt
openssl x509 -in alice.crt -noout -subject -enddate
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
certificatesigningrequest.certificates.k8s.io/alice approved
subject=O=dev, CN=alice
notAfter=Dec  4 10:20:31 2026 GMT
```

Créez un kubeconfig pour Alice et donnez au **groupe** `dev` le rôle prédéfini `view` dans `lab15` :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl config set-credentials alice --client-certificate=alice.crt --client-key=alice.key --embed-certs
kubectl config set-context alice@lab --cluster=minikube --user=alice --namespace=lab15
kubectl create rolebinding dev-view --clusterrole=view --group=dev
kubectl --context=alice@lab get pods
kubectl --context=alice@lab delete pod web
kubectl --context=alice@lab get secrets
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME   READY   STATUS    RESTARTS   AGE
web    1/1     Running   0          4m
Error from server (Forbidden): pods "web" is forbidden: User "alice" cannot delete resource "pods" ...
Error from server (Forbidden): secrets is forbidden: User "alice" cannot list resource "secrets" ...
```

Le rôle `view` exclut volontairement les Secrets.

### Étape 4 — Isoler les Pods sur le réseau

Créez une base et une API, plus un Pod « intrus » :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl run db --image=nginx:1.28-alpine --labels=role=db --expose --port=80
kubectl run api --image=busybox:1.36 --labels=role=api -- sleep 7200
kubectl run intrus --image=busybox:1.36 --labels=role=intrus -- sleep 7200
kubectl exec api -- wget -qO- -T 2 http://db | grep -c nginx
kubectl exec intrus -- wget -qO- -T 2 http://db | grep -c nginx
```

Les deux réussissent (`2`) : par défaut, tout est ouvert. Interdisez tout trafic entrant dans le namespace, puis autorisez uniquement `api` → `db` :

$\color{#8250df}{\textsf{Fichier}}$ [`netpol.yaml`](manifestes/netpol.yaml)

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy                 # pare-feu entre Pods (appliqué par le plugin réseau)
metadata:
  name: refus-par-defaut
spec:
  podSelector: {}                   # Pods protégés ; {} = tous les Pods du namespace
  policyTypes: [Ingress]            # sens filtré ; sans règle ingress, aucun trafic entrant autorisé
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: db-depuis-api
spec:
  podSelector:
    matchLabels:
      role: db                      # cible : la base
  policyTypes: [Ingress]
  ingress:                          # trafic entrant autorisé
    - from:                         # sources autorisées
        - podSelector:
            matchLabels:
              role: api             # seule source autorisée
      ports:
        - port: 80
          protocol: TCP             # protocole autorisé (TCP par défaut)
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f netpol.yaml
kubectl exec api -- wget -qO- -T 2 http://db | grep -c nginx
kubectl exec intrus -- wget -qO- -T 2 http://db
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
2
wget: download timed out
command terminated with exit code 1
```

> **Attention** — Les NetworkPolicies ne sont appliquées que si le plugin réseau les prend en charge. Calico le fait ; d'autres CNI (Flannel seul, par exemple) les ignorent **sans erreur**.

---

## 5. Exercice

1. Donnez au compte `supervision` le droit de lister les **nœuds** (ressource non namespacée). Quel couple d'objets faut-il ?
2. Autorisez l'accès à `db` depuis les Pods du namespace `default` portant `role=admin` (`namespaceSelector` + `podSelector`).
3. Avec `refus-par-defaut` en place, `api` peut-elle encore résoudre des noms DNS ? Pourquoi ?

---

## 6. Nettoyage

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl delete namespace lab15
kubectl delete csr alice
kubectl config delete-context alice@lab; kubectl config delete-user alice
kubectl config set-context --current --namespace=default
```

---

## À retenir

| Question | Mécanisme | Vérification |
|---|---|---|
| Qui peut faire quoi sur l'API ? | RBAC : Role + RoleBinding | `kubectl auth can-i … --as=…` |
| Qui est l'appelant ? | Certificat (CN/O), jeton de ServiceAccount | `kubectl auth whoami` |
| Qui parle à qui ? | NetworkPolicy (si le CNI l'applique) | Test réel depuis un Pod |
