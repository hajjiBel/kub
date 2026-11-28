<h1 align="center">LAB 02 — Installer un cluster Kubernetes avec Minikube</h1>

<p align="center"><em>Comprendre l'architecture de Kubernetes, puis construire un cluster de trois nœuds, un control plane et deux workers, et vérifier que tous ses composants communiquent.</em></p>

## Objectifs

À la fin de ce lab, vous saurez :

- nommer les composants d'un cluster et expliquer le rôle de chacun ;
- décrire le chemin d'une demande, de `kubectl` jusqu'au conteneur ;
- démarrer un cluster Minikube de trois nœuds avec un réseau Calico ;
- vérifier l'état des nœuds et des composants système ;
- publier une application de test vers le navigateur Windows.

---

## 1. Mise en situation

La VM `k8s-lab` du LAB 01 est prête. Vous allez y démarrer un cluster Kubernetes avec **Minikube**. Minikube automatise ce qu'un administrateur fait avec `kubeadm` sur de vrais serveurs : le cluster obtenu a les mêmes composants et répond aux mêmes commandes qu'un cluster de production.

---

## 2. Notions théoriques

### 2.1 Le cluster : un cerveau et des bras

Un cluster Kubernetes réunit des machines, les **nœuds**, en un seul ensemble que l'on pilote comme un tout. Le **control plane** est le cerveau : il reçoit les demandes, mémorise l'état voulu et décide où exécuter chaque application. Les **workers** sont les bras : ils exécutent les conteneurs.

![Les composants d'un cluster Kubernetes](img/lab02-fig1.svg)

| Composant | Où ? | Rôle |
|---|---|---|
| kube-apiserver | control plane | Unique porte d'entrée : tout passe par son API REST, y compris les autres composants |
| etcd | control plane | Base clé-valeur qui mémorise tout l'état du cluster |
| kube-scheduler | control plane | Choisit le nœud de chaque nouveau Pod selon les ressources et les contraintes |
| kube-controller-manager | control plane | Boucles qui ramènent sans cesse l'état réel vers l'état voulu |
| kubelet | chaque nœud | Agent qui démarre et surveille les Pods attribués à son nœud |
| kube-proxy | chaque nœud | Programme les règles réseau des Services |
| containerd | chaque nœud | Runtime : télécharge les images et exécute les conteneurs |

### 2.2 Du manifeste au conteneur

Kubernetes est **déclaratif** : vous décrivez l'état voulu (« je veux ce Pod »), vous ne donnez pas d'ordres pas à pas. Chaque composant **surveille l'API** et agit quand il voit du travail pour lui.

![Le trajet d'une demande de Pod dans le cluster](img/lab02-fig2.svg)

Retenez ce trajet : il sert à dépanner. Un Pod `Pending` est bloqué à l'étape 3 (aucun nœud ne convient), un Pod `ImagePullBackOff` à l'étape 5 (image introuvable).

### 2.3 Ce que fait minikube start

Minikube crée des « nœuds » (ici des conteneurs Docker), puis exécute **kubeadm**, l'outil officiel d'installation, pour initialiser le control plane et faire rejoindre les workers. Il installe ensuite le plugin réseau et écrit le fichier de connexion de `kubectl`.

![Les étapes automatisées par minikube start](img/lab02-fig3.svg)

| Option | Rôle dans notre cluster |
|---|---|
| `--driver=docker` | Chaque nœud est un conteneur Docker de la VM |
| `--nodes=3` | 1 control plane + 2 workers |
| `--cni=calico` | Réseau des Pods qui applique aussi les NetworkPolicies (LAB 15) |
| `--container-runtime=containerd` | Même runtime qu'en production ; outil `crictl` disponible |
| `--cpus` / `--memory` | Ressources de chaque nœud |

---

## 3. Énoncé

Dans la VM `k8s-lab` :

1. Démarrez un cluster Minikube de trois nœuds (un control plane, deux workers) avec le réseau Calico et le runtime containerd.
2. Vérifiez l'état des nœuds et des composants système, puis rendez le cluster conforme à la production : taint sur le control plane, rôle `worker` sur les deux autres nœuds.
3. Entrez dans un nœud et repérez les Pods statiques du control plane.
4. Lancez un premier Pod nginx et affichez sa page d'accueil dans le navigateur Windows.
5. Sauvegardez l'état de la VM dans un instantané.

---

## 4. Réalisation pas à pas

### Étape 1 — Démarrer le cluster

Dans la VM (`vagrant ssh`) :

$\color{#0969da}{\textsf{Commandes}}$

```bash
minikube start \
  --driver=docker --nodes=3 --cpus=2 --memory=2048 \
  --cni=calico --container-runtime=containerd \
  --kubernetes-version=v1.36.0
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
😄  minikube v1.37.x on Ubuntu 24.04
✨  Using the docker driver based on user configuration
👍  Starting "minikube" primary control-plane node in "minikube" cluster
🔗  Configuring Calico (Container Networking Interface) ...
👍  Starting "minikube-m02" worker node in "minikube" cluster
👍  Starting "minikube-m03" worker node in "minikube" cluster
🏄  Done! kubectl is now configured to use "minikube" cluster and "default" namespace by default
```

> **Attention** — Si Minikube refuse la version demandée (`Specified Kubernetes version … is newer than the newest supported version`), remplacez `v1.36.0` par `stable`. Les labs fonctionnent avec toute version 1.33 ou plus récente.

Le démarrage prend 4 à 8 minutes la première fois (téléchargement des images). Pendant ce temps, relisez le tableau des composants.

### Étape 2 — Vérifier le cluster

$\color{#0969da}{\textsf{Commandes}}$

```bash
minikube status
kubectl get nodes -o wide
kubectl get pods -n kube-system -o wide
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
minikube
type: Control Plane
host: Running
kubelet: Running
apiserver: Running
...
NAME           STATUS   ROLES           AGE   VERSION   INTERNAL-IP    CONTAINER-RUNTIME
minikube       Ready    control-plane   3m    v1.36.0   192.168.49.2   containerd://2.x
minikube-m02   Ready    <none>          2m    v1.36.0   192.168.49.3   containerd://2.x
minikube-m03   Ready    <none>          1m    v1.36.0   192.168.49.4   containerd://2.x
NAME                                       READY   STATUS    NODE
calico-node-4kq2x                          1/1     Running   minikube
calico-node-8mz7p                          1/1     Running   minikube-m02
coredns-7c65d6cfc9-8xk2p                   1/1     Running   minikube
etcd-minikube                              1/1     Running   minikube
kube-apiserver-minikube                    1/1     Running   minikube
kube-proxy-2q9wd                           1/1     Running   minikube-m03
...
```

Retrouvez dans cette liste chaque composant du schéma de la partie 2.1. `etcd`, `kube-apiserver`, `kube-scheduler` et `kube-controller-manager` n'existent que sur `minikube` ; `kube-proxy` et `calico-node` existent **sur chaque nœud**.

#### Rendre le cluster conforme à la production

Sur un cluster kubeadm de production, le control plane refuse les Pods applicatifs grâce à une **taint**, et les workers portent un rôle. Minikube ne le fait pas : faisons-le, pour que la suite des labs se comporte comme en production.

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl taint node minikube node-role.kubernetes.io/control-plane:NoSchedule
kubectl label node minikube-m02 minikube-m03 node-role.kubernetes.io/worker=
kubectl get nodes
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME           STATUS   ROLES           AGE   VERSION
minikube       Ready    control-plane   6m    v1.36.0
minikube-m02   Ready    worker          5m    v1.36.0
minikube-m03   Ready    worker          4m    v1.36.0
```

### Étape 3 — Entrer dans un nœud

Un nœud Minikube est un conteneur, mais on y entre comme sur un serveur :

$\color{#0969da}{\textsf{Commandes}}$

```bash
docker ps --format '{{.Names}}\t{{.Status}}'          # les 3 « nœuds »
minikube ssh -n minikube -- ls /etc/kubernetes/manifests
minikube ssh -n minikube-m02 -- sudo crictl ps --name calico
minikube ssh -n minikube-m02 -- systemctl is-active kubelet
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
minikube-m03   Up 6 minutes
minikube-m02   Up 7 minutes
minikube       Up 8 minutes
etcd.yaml  kube-apiserver.yaml  kube-controller-manager.yaml  kube-scheduler.yaml
CONTAINER      IMAGE          CREATED         STATE     NAME          POD ID
3f2a8b71c09e   4e42b6f329bc   6 minutes ago   Running   calico-node   8b71c09e3f2a
active
```

> **Info** — Les fichiers de `/etc/kubernetes/manifests/` sont des **Pods statiques** : le kubelet du control plane les lance directement, sans passer par l'API. C'est ainsi que l'API server peut démarrer… avant que l'API existe.

### Étape 4 — Premier Pod et accès depuis Windows

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl run test --image=nginx:1.28-alpine
kubectl get pod test -o wide
kubectl port-forward --address 0.0.0.0 pod/test 8080:80 &
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME   READY   STATUS    RESTARTS   AGE   IP             NODE
test   1/1     Running   0          8s    10.244.120.65  minikube-m02
Forwarding from 0.0.0.0:8080 -> 80
```

Le Pod reçoit une IP du réseau des Pods (`10.244.0.0/16`) et s'exécute sur un **worker** : la taint protège le control plane. Ouvrez `http://192.168.56.10:8080` dans le navigateur Windows : la page d'accueil de nginx s'affiche.

$\color{#0969da}{\textsf{Commandes}}$

```bash
kill %1
kubectl delete pod test
```

> **Astuce** — Ce geste, `kubectl port-forward --address 0.0.0.0 <objet> <port-VM>:<port-cible> &`, est la façon d'ouvrir **toute** application des labs depuis Windows. `--address 0.0.0.0` est indispensable : sans lui, le tunnel n'écoute que sur `127.0.0.1` de la VM.

---

## 5. Exercice : explorer le cluster

1. Combien de Pods tournent dans `kube-system` ? Lesquels existent en un exemplaire **par nœud** ?
2. Sur quel nœud tourne `kube-scheduler` ? Pourquoi pas ailleurs ?
3. Dans le trajet d'une demande (partie 2.2), à quelle étape serait bloqué un Pod demandant 64 Go de mémoire ?
4. Quelle commande `minikube` donne l'IP du control plane ? Comparez avec `kubectl cluster-info`.

---

## 6. Sauvegarder l'état

$\color{#0969da}{\textsf{Commandes}}$

```bash
exit
```

$\color{#0969da}{\textsf{Commandes PowerShell · Windows}}$

```powershell
vagrant snapshot save cluster-propre
```

---

## À retenir

| Commande | Effet |
|---|---|
| `minikube start --nodes=3 …` | Crée et démarre le cluster |
| `minikube status` / `minikube node list` | État du cluster / liste des nœuds |
| `minikube ssh -n <nœud>` | Entrer dans un nœud |
| `minikube stop` / `minikube delete` | Arrêter / détruire le cluster |
