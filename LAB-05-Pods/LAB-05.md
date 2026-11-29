<h1 align="center">LAB 05 — Créer, explorer et diagnostiquer des Pods</h1>

<p align="center"><em>Le Pod est la plus petite unité que Kubernetes sait déployer. Créez-en, entrez dedans, faites-les communiquer, faites cohabiter deux conteneurs, puis diagnostiquez trois pannes.</em></p>

## Objectifs

À la fin de ce lab, vous saurez :

- écrire le manifeste YAML d'un Pod et le créer ;
- entrer dans un conteneur, lire ses journaux, accéder à son service ;
- vérifier que deux Pods communiquent directement par leur IP ;
- faire partager un volume à deux conteneurs d'un même Pod ;
- reconnaître `ImagePullBackOff`, `CrashLoopBackOff` et `Pending`.

---

## 1. Mise en situation

L'équipe Web veut héberger son serveur nginx sur le cluster. Avant d'industrialiser avec des Deployments, vous devez maîtriser l'objet de base : le **Pod**.

---

## 2. Notions théoriques

### 2.1 Le Pod, plus petite unité de Kubernetes

Kubernetes ne lance jamais un conteneur seul : il lance des **Pods**. Un Pod est une enveloppe qui contient **un ou plusieurs conteneurs** placés ensemble sur le même nœud, qui partagent **une adresse IP**, le même `localhost` et, s'ils le déclarent, des **volumes**. Dans 9 cas sur 10, un Pod contient un seul conteneur.

![Ce que partagent les conteneurs d'un même Pod](img/lab05-fig1.svg)

Un Pod est **éphémère** : s'il est supprimé ou si son nœud tombe, il ne revient pas. On ne le répare pas, on le remplace par un nouveau Pod, avec une nouvelle IP. C'est le rôle des contrôleurs (LAB 08 et 12).

| Champ du manifeste | Rôle |
|---|---|
| `metadata.name`, `metadata.labels` | Nom unique dans le namespace, étiquettes pour le retrouver |
| `spec.containers[].name` / `image` | Nom du conteneur, image à exécuter |
| `spec.containers[].ports` | Ports écoutés (documentation) |
| `spec.containers[].command` / `args` | Remplacer la commande de l'image |

### 2.2 Le réseau des Pods

Kubernetes impose un modèle réseau simple : **chaque Pod a sa propre IP**, et **tout Pod peut joindre tout autre Pod** par cette IP, sur n'importe quel nœud, sans traduction d'adresse. C'est le plugin réseau (CNI), ici **Calico**, qui réalise ce réseau « plat » entre les nœuds.

![Deux Pods sur deux nœuds communiquent directement par leurs IP](img/lab05-fig2.svg)

Ces IP changent à chaque recréation de Pod : on ne les utilise jamais en dur. Le **Service** (LAB 10) fournira un nom et une adresse stables.

### 2.3 Plusieurs conteneurs dans un Pod

On place deux conteneurs dans le même Pod quand ils sont **indissociables** : ils doivent tourner sur la même machine, partager des fichiers ou dialoguer par `localhost`. Le conteneur principal fait le travail ; le conteneur d'appoint, appelé **sidecar**, l'assiste.

| Motif | Exemple |
|---|---|
| Sidecar | Un agent qui expédie les journaux, un proxy de service mesh |
| Producteur / consommateur | Un conteneur génère des fichiers que l'autre sert (cet exercice) |
| initContainer | Une préparation qui s'exécute avant le conteneur principal (LAB 06) |

Deux applications indépendantes, un site Web et sa base de données par exemple, vont dans **deux Pods** distincts : on doit pouvoir les mettre à l'échelle séparément.

### 2.4 Le cycle de vie d'un Pod

Un Pod passe par des **phases**. La colonne `STATUS` de `kubectl get pods` affiche la phase ou, quand un conteneur est bloqué, la **raison** de ce blocage. Savoir lire ce statut indique où chercher.

![Phases d'un Pod et principaux états d'erreur](img/lab05-fig3.svg)

| Statut | Où en est le Pod ? |
|---|---|
| `Pending` | Accepté par l'API, aucun nœud ne lui convient encore |
| `ContainerCreating` | Placé : image en téléchargement, volumes en montage |
| `ImagePullBackOff` | L'image est introuvable ou inaccessible |
| `CrashLoopBackOff` | Le conteneur démarre puis s'arrête en erreur, en boucle |
| `Completed` | Conteneur terminé avec le code 0 (normal pour un traitement ponctuel) |

---

## 3. Énoncé

Dans un namespace dédié `lab05` :

1. Écrivez le manifeste d'un Pod nginx `www`, créez-le, entrez dans son conteneur, lisez ses journaux et affichez sa page d'accueil.
2. Créez un Pod de test `debug` et vérifiez qu'il joint `www` directement par son IP.
3. Créez un Pod `multi` dont les deux conteneurs partagent un volume : l'un écrit une page, nginx la sert.
4. Lancez trois Pods défectueux et trouvez la cause de chaque panne avec la bonne commande.

---

## 4. Réalisation pas à pas

### Étape 1 — Préparer l'espace de travail

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl create namespace lab05
kubectl config set-context --current --namespace=lab05
mkdir -p ~/lab05 && cd ~/lab05
```

### Étape 2 — Premier Pod

Un Pod regroupe un ou plusieurs conteneurs qui partagent **une adresse IP** et, éventuellement, des **volumes**. Créez le fichier avec `nano www.yaml` :

$\color{#8250df}{\textsf{Fichier}}$ [`www.yaml`](manifestes/www.yaml)

```yaml
apiVersion: v1
kind: Pod                         # plus petite unité déployable
metadata:
  name: www
  labels:
    app: www
spec:                             # état désiré de l'objet
  containers:                     # liste des conteneurs du Pod
    - name: nginx                 # nom du conteneur, utilisé par exec et logs
      image: nginx:1.28-alpine    # image à exécuter (nom:tag)
      ports:                      # ports déclarés du conteneur
        - containerPort: 80       # informatif : documente le port écouté
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f www.yaml
kubectl get pods -o wide
kubectl describe pod www | grep -E 'Image:|Node:|IP:'
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME   READY   STATUS    RESTARTS   AGE   IP              NODE
www    1/1     Running   0          9s    10.244.194.66   minikube-m02
    Node:         minikube-m02/192.168.49.3
    IP:           10.244.194.66
    Image:        nginx:1.28-alpine
```

Entrez dans le conteneur, puis lisez ses journaux :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl exec -it www -c nginx -- sh
```

$\color{#0969da}{\textsf{Commandes · conteneur nginx}}$

```bash
nginx -v                      # version du binaire
hostname                      # = nom du Pod
exit
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl port-forward pod/www 8080:80 &       # tunnel temporaire vers le Pod
curl -s localhost:8080 | grep title
kill %1
kubectl logs www --tail=3
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
nginx version: nginx/1.28.x
<title>Welcome to nginx!</title>
127.0.0.1 - - [26/Nov/2026:10:12:30 +0000] "GET / HTTP/1.1" 200 615 "-" "curl/8.5.0" "-"
```

> **Info** — `port-forward` ne sert qu'au diagnostic : le tunnel passe par l'API et se ferme avec la commande. Pour exposer durablement un Pod, on utilise un **Service** (LAB 10).

### Étape 3 — Réseau entre Pods

Chaque Pod reçoit sa propre IP, joignable depuis **tous** les autres Pods, quel que soit leur nœud, sans NAT. Créez un Pod de test qui ne fait qu'attendre :

$\color{#8250df}{\textsf{Fichier}}$ [`debug.yaml`](manifestes/debug.yaml)

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: debug
spec:
  containers:
    - name: debug
      image: busybox:1.36
      command: ["sleep", "7200"]     # remplace l'ENTRYPOINT de l'image ; garde le conteneur actif 2 h
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f debug.yaml
kubectl get pods -o wide
WWW=$(kubectl get pod www -o jsonpath='{.status.podIP}')
kubectl exec debug -- ping -c 3 $WWW
kubectl exec debug -- wget -qO- http://$WWW | grep title
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
3 packets transmitted, 3 packets received, 0% packet loss
<title>Welcome to nginx!</title>
```

> **Info** — Si `debug` et `www` sont sur deux workers différents, le paquet a traversé le réseau des nœuds (`192.168.49.0/24`), acheminé par Calico. Les Pods ignorent tout de cette mécanique.

### Étape 4 — Deux conteneurs dans un Pod

Un conteneur `producteur` écrit une page toutes les 5 secondes dans un volume partagé ; nginx la sert.

$\color{#8250df}{\textsf{Fichier}}$ [`pod-multi.yaml`](manifestes/pod-multi.yaml)

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: multi
spec:
  volumes:                                 # volumes déclarés au niveau du Pod
    - name: partage                        # nom référencé par volumeMounts
      emptyDir: {}                         # volume vide créé avec le Pod, supprimé avec lui
  containers:
    - name: nginx
      image: nginx:1.28-alpine
      volumeMounts:                        # où le volume apparaît dans ce conteneur
        - name: partage
          mountPath: /usr/share/nginx/html # chemin de montage dans le conteneur
    - name: producteur                     # second conteneur, même Pod (même réseau, volume partagé)
      image: busybox:1.36
      command: ["sh", "-c", "while true; do date > /data/index.html; sleep 5; done"]
      volumeMounts:
        - name: partage
          mountPath: /data
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f pod-multi.yaml
kubectl get pod multi                                  # READY 2/2
kubectl exec multi -c producteur -- wget -qO- http://localhost
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME    READY   STATUS    RESTARTS   AGE
multi   2/2     Running   0          12s
Thu Nov 26 10:20:05 UTC 2026
```

Le conteneur `producteur` joint nginx par `localhost` : les conteneurs d'un Pod partagent la même pile réseau.

### Étape 5 — Diagnostiquer trois pannes

Le fichier `pannes.yaml` du dépôt crée trois Pods défectueux. Lancez-le **sans le lire**.

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f /vagrant/manifests/lab05/pannes.yaml
kubectl get pods -l scenario=panne
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME          READY   STATUS             RESTARTS      AGE
panne-image   0/1     ImagePullBackOff   0             40s
panne-crash   0/1     CrashLoopBackOff   3 (25s ago)   40s
panne-geant   0/1     Pending            0             40s
```

Pour chaque Pod, trouvez la cause avec la bonne commande :

| STATUS | Première commande | Ce qu'il faut chercher |
|---|---|---|
| `ImagePullBackOff` | `kubectl describe pod <pod>` | Événement `Failed to pull image` : nom ou tag erroné |
| `CrashLoopBackOff` | `kubectl logs <pod> --previous` | Message d'erreur de l'application avant sa sortie |
| `Pending` | `kubectl describe pod <pod>` | Événement `FailedScheduling` : aucun nœud ne convient |

> **Astuce** — `kubectl get events --field-selector involvedObject.name=<pod>` n'affiche que les événements d'un objet.

---

## 5. Exercice

Écrivez `cache.yaml` : un Pod `cache` avec le label `tier=backend`, un conteneur `redis` (`redis:8-alpine`, port 6379), puis :

1. Vérifiez depuis `debug` que le port 6379 répond : `kubectl exec debug -- nc -zv <IP> 6379`.
2. Que devient l'IP du Pod si vous le supprimez puis le recréez ?
3. Pourquoi un Pod seul n'est-il pas adapté à la production ?

---

## 6. Nettoyage

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl delete namespace lab05
kubectl config set-context --current --namespace=default
```

---

## À retenir

| Besoin | Commande |
|---|---|
| Entrer dans un conteneur | `kubectl exec -it <pod> [-c <conteneur>] -- sh` |
| Journaux (instance tuée) | `kubectl logs <pod> [--previous]` |
| Tester sans Service | `kubectl port-forward pod/<pod> 8080:80` |
| Comprendre un Pod bloqué | `kubectl describe pod <pod>` |
