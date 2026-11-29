<h1 align="center">LAB 04 — Organiser le cluster avec les namespaces</h1>

<p align="center"><em>Découper un cluster partagé en espaces de noms, y déployer la même application deux fois, et mesurer ce qu'un namespace isole vraiment.</em></p>

## Objectifs

À la fin de ce lab, vous saurez :

- créer des namespaces de façon impérative et déclarative ;
- créer et lister des objets dans un namespace donné ;
- changer le namespace par défaut de votre contexte ;
- expliquer ce qu'un namespace isole, et ce qu'il n'isole pas.

---

## 1. Mise en situation

Le cluster est partagé entre deux environnements : `development` et `production`. Chaque environnement doit pouvoir utiliser les **mêmes noms** d'objets sans conflit, et un environnement doit pouvoir être supprimé d'un seul geste.

---

## 2. Notions théoriques

### 2.1 Qu'est-ce qu'un namespace ?

Un **namespace** est un espace de noms : une partition logique du cluster dans laquelle on range des objets. Il sert à séparer des **équipes**, des **environnements** (développement, production) ou des **applications** qui partagent le même cluster. Deux objets peuvent porter le même nom s'ils sont dans deux namespaces différents.

![Des namespaces dans un cluster, et les objets qui n'appartiennent à aucun namespace](img/lab04-fig1.svg)

Certains objets sont **globaux** au cluster et n'appartiennent à aucun namespace : les nœuds, les namespaces eux-mêmes, les PersistentVolumes, les StorageClasses, les ClusterRoles. La commande `kubectl api-resources --namespaced=false` les liste.

### 2.2 Le contexte courant

Le **contexte** de `kubectl` (vu au LAB 03) contient un namespace par défaut, `default` au départ. Toute commande sans `-n` s'y applique. Changer ce namespace par défaut évite de répéter `-n`, mais rend aussi plus facile une erreur de cible : vérifiez toujours où vous êtes avant de supprimer.

### 2.3 Ce qu'isole un namespace

| Un namespace isole… | Il n'isole pas… |
|---|---|
| Les noms des objets | Le réseau : tout Pod joint tout Pod (sauf NetworkPolicy, LAB 15) |
| Les droits : un Role vaut pour un namespace (LAB 15) | Les nœuds : les Pods de tous les namespaces se mélangent sur les mêmes machines |
| Les budgets : ResourceQuota, LimitRange (LAB 16) | Les objets globaux : PV, StorageClass, nœuds |

Un namespace est donc une frontière **administrative**, pas une frontière de sécurité à lui seul.

---

## 3. Énoncé

Sur le cluster du LAB 02 :

1. Listez les namespaces existants et repérez ce que contient chacun.
2. Créez deux environnements, `development` et `production` : le premier en ligne de commande, le second par un manifeste.
3. Déployez un Pod nginx dans chaque namespace, dont deux Pods portant le même nom.
4. Changez le namespace par défaut de votre contexte, puis revenez à `default`.
5. Vérifiez qu'un Pod de `development` peut joindre un Pod de `production`.
6. Supprimez les deux environnements d'une seule commande.

---

## 4. Réalisation pas à pas

### Étape 1 — Les namespaces existants

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl get namespaces
kubectl get pods -A --no-headers | awk '{print $1}' | sort | uniq -c
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME              STATUS   AGE
default           Active   1d
kube-node-lease   Active   1d
kube-public       Active   1d
kube-system       Active   1d
     14 kube-system
```

| Namespace | Contenu |
|---|---|
| `default` | Objets créés sans namespace explicite |
| `kube-system` | Composants du cluster : API, etcd, CoreDNS, kube-proxy |
| `kube-public` | Lisible par tous, même sans authentification |
| `kube-node-lease` | Battements de cœur des nœuds |

### Étape 2 — Créer deux environnements

De façon impérative pour le premier, déclarative pour le second :

$\color{#0969da}{\textsf{Commandes}}$

```bash
mkdir -p ~/lab04 && cd ~/lab04
kubectl create namespace development
```

$\color{#8250df}{\textsf{Fichier}}$ [`ns-production.yaml`](manifestes/ns-production.yaml)

```yaml
apiVersion: v1                # version de l'API : v1 = groupe « core »
kind: Namespace               # type de ressource créée
metadata:                     # identité de l'objet (nom, labels…)
  name: production            # nom unique de la ressource
  labels:                     # étiquettes clé/valeur pour trier et sélectionner
    env: production
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f ns-production.yaml
kubectl get ns --show-labels | grep -E 'development|production'
```

### Étape 3 — Déployer dans chaque namespace

Créez trois Pods `nginx:1.28-alpine` : un par namespace.

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl run www-0 --image=nginx:1.28-alpine                       # namespace default
kubectl run www-1 --image=nginx:1.28-alpine -n development
kubectl run www-2 --image=nginx:1.28-alpine -n production
kubectl run www-1 --image=nginx:1.28-alpine -n production        # même nom, autre namespace : accepté
kubectl get pods -A -l run --sort-by=.metadata.namespace
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAMESPACE     NAME    READY   STATUS    RESTARTS   AGE
default       www-0   1/1     Running   0          20s
development   www-1   1/1     Running   0          18s
production    www-1   1/1     Running   0          10s
production    www-2   1/1     Running   0          15s
```

> **Info** — Le **nom** d'un objet est unique dans son namespace. Les nœuds, les namespaces eux-mêmes ou les PersistentVolumes ne sont pas « namespacés » : `kubectl api-resources --namespaced=false` les liste.

### Étape 4 — Changer de contexte

Taper `-n production` à chaque commande est source d'erreurs. Changez le namespace par défaut de votre contexte :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl config set-context --current --namespace=production
kubectl get pods                                   # pods de production, sans -n
kubectl config view --minify -o jsonpath='{..namespace}{"\n"}'
kubectl config set-context --current --namespace=default
```

> **Attention** — Après un changement de contexte, un `kubectl delete` sans `-n` agit sur le namespace **courant**. Vérifiez-le avant toute suppression.

### Étape 5 — Ce qu'un namespace n'isole pas

Un namespace est une frontière de **noms** et de **droits**, pas de réseau. Depuis `development`, interrogez le Pod de `production` :

$\color{#0969da}{\textsf{Commandes}}$

```bash
IP=$(kubectl get pod www-2 -n production -o jsonpath='{.status.podIP}')
kubectl run client -n development --image=busybox:1.36 --rm -it --restart=Never -- wget -qO- -T 3 http://$IP | head -4
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
<!DOCTYPE html>
<html>
<head>
<title>Welcome to nginx!</title>
```

La requête passe : par défaut, **tous les Pods se joignent**, quel que soit leur namespace. Le cloisonnement réseau passe par des **NetworkPolicies** (LAB 15), et celui des ressources par des **ResourceQuotas** (LAB 16).

### Étape 6 — Supprimer un environnement

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl delete namespace development production
kubectl get pods -A -l run
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAMESPACE   NAME    READY   STATUS    RESTARTS   AGE
default     www-0   1/1     Running   0          6m
```

Supprimer un namespace supprime **tout son contenu**. Seul `www-0`, dans `default`, subsiste.

---

## 5. Exercice

1. Créez un namespace `equipe-a` avec le label `equipe=a`, par un manifeste.
2. Créez-y un Pod `web` (`nginx:1.28-alpine`), puis un second Pod `web` dans `default`.
3. Listez **uniquement** les namespaces qui portent le label `equipe`.
4. Pourquoi ne faut-il pas supprimer `kube-system` ? Que contiendrait un namespace `kube-system` d'un autre cluster ?

---

## 6. Nettoyage

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl delete pod www-0 web --ignore-not-found
kubectl delete namespace equipe-a --ignore-not-found
```

---

## À retenir

| Action | Commande |
|---|---|
| Lister tous les objets | `kubectl get pods -A` |
| Cibler un namespace | `-n <ns>` |
| Namespace par défaut | `kubectl config set-context --current --namespace=<ns>` |
| Supprimer un environnement | `kubectl delete namespace <ns>` (tout son contenu) |
