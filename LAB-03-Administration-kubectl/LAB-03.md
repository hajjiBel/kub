<h1 align="center">LAB 03 — Administrer le cluster avec kubectl</h1>

<p align="center"><em>Apprendre la grammaire de kubectl pour explorer, interroger et diagnostiquer le cluster construit au LAB 02.</em></p>

## Objectifs

À la fin de ce lab, vous saurez :

- construire une commande `kubectl` : verbe, type, nom, options ;
- choisir un format de sortie : `wide`, `yaml`, `jsonpath`, `custom-columns` ;
- trouver seul la documentation d'un champ avec `kubectl explain` ;
- lire les événements et les journaux, et observer les appels faits à l'API.

---

## 1. Mise en situation

Vous êtes d'astreinte. Un collègue vous demande sur quel nœud tourne CoreDNS, quelle version de Kubernetes exécute chaque nœud et ce qui s'est passé dans le cluster depuis une heure. Tout se trouve dans l'API ; `kubectl` est votre outil pour l'interroger.

---

## 2. Notions théoriques

### 2.1 kubectl, un client de l'API

`kubectl` ne parle jamais directement aux nœuds. Il lit dans `~/.kube/config` l'adresse du cluster, le certificat de l'utilisateur et le namespace par défaut, regroupés dans un **contexte**, puis transforme chaque commande en **requête HTTPS** vers l'API server. Celui-ci vérifie l'identité (authentification), les droits (autorisation, LAB 15), valide l'objet, puis le lit ou l'écrit dans etcd.

![De la commande kubectl à etcd](img/lab03-fig1.svg)

Tout outil qui sait parler HTTPS peut donc piloter Kubernetes : le tableau de bord, Helm, Argo CD, ou un simple `curl`. `minikube start` a écrit le contexte `minikube` dans votre kubeconfig.

### 2.2 L'anatomie d'un objet Kubernetes

Tout ce que manipule Kubernetes est un **objet** de l'API : Pod, Service, Deployment, nœud… Ils ont tous la même structure. Vous écrivez `apiVersion`, `kind`, `metadata` et surtout `spec`, l'**état voulu**. Le cluster écrit `status`, l'**état observé**, et travaille en permanence à rapprocher les deux.

![Les cinq champs de tout objet, et la répartition des rôles](img/lab03-fig2.svg)

| Approche | Exemple | Usage |
|---|---|---|
| Impérative | `kubectl run`, `kubectl create`, `kubectl scale` | Tests rapides, dépannage |
| Déclarative | `kubectl apply -f fichier.yaml` | Production : les fichiers vont dans Git, `apply` est rejouable |

Les formats de sortie ci-dessous servent à lire ces objets : `-o yaml` montre l'objet entier, `spec` et `status` compris.

---

## 3. Énoncé

Avec `kubectl` uniquement :

1. Vérifiez que votre poste de travail est prêt : contexte courant, alias `k` et complétion.
2. Explorez le cluster avec les verbes `get` et `describe` : nœuds, Pods système, état d'un nœud.
3. Affichez les mêmes informations dans différents formats de sortie (`yaml`, `jsonpath`, `custom-columns`).
4. Retrouvez la documentation d'un champ avec `kubectl explain`.
5. Lisez les événements et les journaux du cluster, puis observez les requêtes que `kubectl` envoie à l'API.

---

## 4. Réalisation pas à pas

### Étape 1 — Configurer son poste de travail

$\color{#0969da}{\textsf{Commandes}}$

```bash
grep -E "alias k=|completion" ~/.bashrc     # installés par le provisionnement de la VM
kubectl config current-context             # minikube
k get no                                   # la complétion fonctionne aussi avec l'alias
```

> **Astuce** — La touche **Tab** complète les verbes, les types **et les noms** d'objets : `kubectl get pods -n kube-system co<Tab>`.

### Étape 2 — La grammaire de kubectl

Toute commande suit le même modèle : `kubectl <verbe> <type> [<nom>] [options]`.

| Verbe | Exemple | Effet |
|---|---|---|
| `get` | `kubectl get pods -A` | Lister des objets (tous les namespaces) |
| `describe` | `kubectl describe node minikube-m02` | Détail lisible + événements |
| `explain` | `kubectl explain pod.spec.containers` | Documentation d'un champ |
| `logs` | `kubectl logs -n kube-system <pod>` | Journaux d'un conteneur |
| `apply` / `delete` | `kubectl apply -f fichier.yaml` | Créer, modifier, supprimer |

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl cluster-info
kubectl api-resources | head -15          # types d'objets, noms courts, namespaced ?
kubectl get nodes
kubectl get pods -n kube-system -o wide
kubectl describe node minikube-m02 | sed -n '/Conditions:/,/Addresses:/p'
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
Kubernetes control plane is running at https://192.168.49.2:8443
CoreDNS is running at https://192.168.49.2:8443/api/v1/namespaces/kube-system/services/kube-dns:dns/proxy
NAME          SHORTNAMES   APIVERSION   NAMESPACED   KIND
...
  MemoryPressure   False   ...   KubeletHasSufficientMemory
  DiskPressure     False   ...   KubeletHasNoDiskPressure
  Ready            True    ...   KubeletReady
```

> **Info** — `kubectl` lit son adresse et ses certificats dans `~/.kube/config`. `kubectl config get-contexts` affiche le cluster, l'utilisateur et le **namespace par défaut** utilisés.

### Étape 3 — Formats de sortie

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl get node minikube-m02 -o yaml | head -30
kubectl get nodes -o jsonpath='{.items[*].metadata.name}{"\n"}'
kubectl get nodes -o custom-columns=NOEUD:.metadata.name,VERSION:.status.nodeInfo.kubeletVersion,IP:.status.addresses[0].address
kubectl get pods -A -o json | jq -r '.items[] | "\(.spec.nodeName)\t\(.metadata.name)"' | sort | head
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
minikube minikube-m02 minikube-m03
NOEUD         VERSION   IP
minikube       v1.36.x   192.168.49.2
minikube-m02   v1.36.x   192.168.49.3
minikube-m03   v1.36.x   192.168.49.4
```

| Format | Usage |
|---|---|
| `-o wide` | Colonnes supplémentaires (IP, nœud) |
| `-o yaml` | Objet complet : point de départ d'un manifeste |
| `-o jsonpath=` | Extraire une valeur pour un script |
| `-o custom-columns=` | Tableau sur mesure |
| `--sort-by=` / `-l` / `--field-selector` | Trier, filtrer par label, par champ |

### Étape 4 — Lire la documentation intégrée

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl explain pod.spec.containers.imagePullPolicy
kubectl explain deployment.spec --recursive | head -20
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
FIELD: imagePullPolicy <string>
ENUM:
    Always
    IfNotPresent
    Never
DESCRIPTION:
    Image pull policy. ...
```

> **Astuce** — Pour écrire un manifeste sans partir de zéro : `kubectl create deployment web --image=nginx:1.28-alpine --dry-run=client -o yaml > web.yaml`.

### Étape 5 — Événements, journaux et API

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl get events -A --sort-by=.lastTimestamp | tail -10
kubectl logs -n kube-system -l k8s-app=kube-dns --tail=5
kubectl get --raw /readyz?verbose | tail -3
kubectl get pods -n kube-system -v=6 2>&1 | grep GET
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
[+]etcd ok
...
readyz check passed
I1126 ... GET https://192.168.49.2:8443/api/v1/namespaces/kube-system/pods?limit=500 200 OK in 9 milliseconds
```

L'option `-v=6` révèle que `kubectl` n'est qu'un **client HTTPS de l'API** : chaque commande devient une requête REST.

---

## 5. Exercice : enquête d'astreinte

Répondez **par une seule commande** à chaque question :

| N° | Question |
|---|---|
| E1 | Sur quels nœuds tournent les Pods CoreDNS ? |
| E2 | Quelle image (avec sa version) utilise `kube-apiserver` ? |
| E3 | Combien de Pods tournent sur `minikube-m03`, tous namespaces confondus ? |
| E4 | Quelle est la capacité mémoire de chaque nœud ? |
| E5 | Quels champs contient `service.spec.ports` ? |

---

## 6. Nettoyage

Rien à supprimer : ce lab n'a créé aucun objet. Conservez l'alias `k` et la complétion pour la suite.

---

## À retenir

| Besoin | Commande |
|---|---|
| Où est l'objet ? | `kubectl get … -o wide` |
| Pourquoi ne démarre-t-il pas ? | `kubectl describe …` puis `kubectl get events` |
| Que dit l'application ? | `kubectl logs …` |
| Quel champ, quelle valeur ? | `kubectl explain …`, `-o jsonpath` |
