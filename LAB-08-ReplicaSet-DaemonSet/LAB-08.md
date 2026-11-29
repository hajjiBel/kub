<h1 align="center">LAB 08 — Garantir des Pods : ReplicaSet et DaemonSet</h1>

<p align="center"><em>Un Pod supprimé était un Pod perdu. Confiez vos Pods à des contrôleurs qui garantissent en permanence leur nombre, ou leur présence sur chaque nœud.</em></p>

## Objectifs

À la fin de ce lab, vous saurez :

- décrire la boucle de réconciliation d'un contrôleur ;
- créer un ReplicaSet, observer son auto-réparation et le mettre à l'échelle ;
- expliquer pourquoi le selector est la pièce maîtresse d'un contrôleur ;
- déployer un agent sur chaque nœud avec un DaemonSet.

---

## 1. Mise en situation

Le site doit tourner en **trois exemplaires** en permanence, même si un Pod plante ou si un administrateur en supprime un par erreur. Par ailleurs, un agent de collecte de journaux doit s'exécuter sur **chaque** nœud du cluster.

---

## 2. Notions théoriques

### 2.1 Le contrôleur et sa boucle de réconciliation

Un **contrôleur** est un programme du control plane (dans le `kube-controller-manager`) qui surveille un type d'objet et **ramène sans fin l'état réel vers l'état désiré**. Il ne reçoit pas d'ordre ; il observe, compare et agit, puis recommence.

![La boucle de réconciliation d'un ReplicaSet](img/lab08-fig1.svg)

C'est ce qui rend Kubernetes **auto-réparateur** : un Pod qui disparaît, pour quelque raison que ce soit, crée un écart que le contrôleur comble aussitôt. Tous les objets « de haut niveau » (ReplicaSet, Deployment, DaemonSet, StatefulSet, Job) reposent sur ce principe.

### 2.2 ReplicaSet ou DaemonSet ?

Les deux contrôleurs créent des Pods à partir d'un modèle (`template`), mais avec un objectif différent : le **ReplicaSet** garantit un **nombre** de copies, placées où le scheduler le décide ; le **DaemonSet** garantit **une copie sur chaque nœud** éligible, y compris sur les nœuds ajoutés plus tard.

![Placement des Pods : nombre fixe ou un par nœud](img/lab08-fig2.svg)

On utilise un DaemonSet pour ce qui doit être **présent partout** : collecte de journaux, supervision des nœuds (node-exporter, LAB 19), réseau (`calico-node`, `kube-proxy`).

---

## 3. Énoncé

Dans un namespace dédié `lab08` :

1. Créez un ReplicaSet `site` de trois Pods nginx.
2. Supprimez un de ses Pods et observez son remplacement, puis changez le nombre de réplicas.
3. Montrez que le ReplicaSet possède tout Pod qui correspond à son selector : ajoutez un Pod « intrus », puis sortez un Pod du ReplicaSet en changeant son label.
4. Déployez un agent de collecte sur chaque nœud du cluster avec un DaemonSet.

---

## 4. Réalisation pas à pas

### Étape 1 — Préparer l'espace de travail

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl create namespace lab08
kubectl config set-context --current --namespace=lab08
mkdir -p ~/lab08 && cd ~/lab08
```

### Étape 2 — Créer un ReplicaSet

$\color{#8250df}{\textsf{Fichier}}$ [`replicaset.yaml`](manifestes/replicaset.yaml)

```yaml
apiVersion: apps/v1
kind: ReplicaSet                  # contrôleur de réplicas (celui que crée un Deployment)
metadata:
  name: site
spec:
  replicas: 3                     # état désiré
  selector:                       # quels Pods ce ReplicaSet possède-t-il ?
    matchLabels:
      app: site
  template:                       # modèle des Pods à créer
    metadata:
      labels:
        app: site                 # doit correspondre au selector
    spec:
      containers:
        - name: nginx
          image: nginx:1.28-alpine
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f replicaset.yaml
kubectl get rs,pods -o wide
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME                   DESIRED   CURRENT   READY   AGE
replicaset.apps/site   3         3         3       8s
NAME             READY   STATUS    RESTARTS   AGE   NODE
pod/site-4xk2p   1/1     Running   0          8s    minikube-m02
pod/site-9qfzt   1/1     Running   0          8s    minikube-m03
pod/site-tm6vd   1/1     Running   0          8s    minikube-m02
```

### Étape 3 — Auto-réparation et mise à l'échelle

Dans un second terminal, suivez les Pods : `kubectl get pods -n lab08 -w`. Puis supprimez-en un :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl delete pod $(kubectl get pods -l app=site -o name | head -1 | cut -d/ -f2)
kubectl get pods -l app=site
kubectl scale rs site --replicas=5
kubectl get rs site
kubectl scale rs site --replicas=2
```

Le Pod supprimé est **remplacé** en une seconde, par un Pod au nom différent. `scale` ne fait que modifier le champ `replicas` : le contrôleur fait le reste.

> **Info** — Le ReplicaSet ne « répare » pas un Pod : il en crée un **nouveau**. Toute donnée écrite dans le conteneur supprimé est perdue (LAB 13).

### Étape 4 — Le selector commande

Un ReplicaSet possède **tout** Pod qui correspond à son selector, même s'il ne l'a pas créé. Créez un Pod « orphelin » portant le label `app=site` :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl run intrus --image=busybox:1.36 --labels=app=site -- sleep 3600
kubectl get pods -l app=site
```

Le ReplicaSet compte désormais 3 Pods pour 2 désirés : il **supprime** l'un d'eux, souvent `intrus`. Inversement, retirer le label d'un Pod le sort du ReplicaSet, qui le remplace aussitôt :

$\color{#0969da}{\textsf{Commandes}}$

```bash
POD=$(kubectl get pods -l app=site -o name | head -1)
kubectl label $POD app=quarantaine --overwrite
kubectl get pods -L app
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME         READY   STATUS    RESTARTS   AGE   APP
site-4xk2p   1/1     Running   0          6m    quarantaine
site-tm6vd   1/1     Running   0          6m    site
site-zp7cw   1/1     Running   0          2s    site
```

> **Astuce** — C'est une technique de diagnostic réelle : on retire le label d'un Pod défaillant pour l'étudier « hors production », pendant qu'un remplaçant sain prend le trafic.

### Étape 5 — Un agent par nœud : DaemonSet

$\color{#8250df}{\textsf{Fichier}}$ [`daemonset.yaml`](manifestes/daemonset.yaml)

```yaml
apiVersion: apps/v1
kind: DaemonSet                                 # un Pod par nœud (pas de champ replicas)
metadata:
  name: collecteur
spec:
  selector:
    matchLabels:
      app: collecteur
  template:
    metadata:
      labels:
        app: collecteur
    spec:
      tolerations:                              # aussi sur le control plane
        - key: node-role.kubernetes.io/control-plane   # teinte standard du control plane (valeur vide)
          effect: NoSchedule
      containers:
        - name: agent
          image: busybox:1.36
          command: ["sh", "-c", "while true; do echo \"$(date) $NODE : $(ls /var/log/pods | wc -l) Pods\"; sleep 30; done"]
          env:                                  # variables d'environnement, une par une
            - name: NODE                        # nom de la variable
              valueFrom:                        # valeur calculée au lieu d'une valeur fixe
                fieldRef: { fieldPath: spec.nodeName }   # API Downward : nom du nœud injecté
          volumeMounts:
            - name: logs
              mountPath: /var/log/pods
              readOnly: true                    # montage en lecture seule
      volumes:
        - name: logs
          hostPath:                             # dossier du nœud lui-même
            path: /var/log/pods                 # chemin sur le nœud
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f daemonset.yaml
kubectl get ds,pods -l app=collecteur -o wide
kubectl logs -l app=collecteur --prefix --tail=1
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME                        DESIRED   CURRENT   READY   NODE SELECTOR   AGE
daemonset.apps/collecteur   3         3         3       <none>          10s
[pod/collecteur-8kq2m/agent] Thu Nov 26 11:02:10 UTC 2026 minikube : 14 Pods
[pod/collecteur-b7x4r/agent] Thu Nov 26 11:02:11 UTC 2026 minikube-m02 : 9 Pods
[pod/collecteur-n2c9d/agent] Thu Nov 26 11:02:11 UTC 2026 minikube-m03 : 10 Pods
```

Un DaemonSet n'a pas de `replicas` : il place **un Pod par nœud éligible**, et en ajoute un automatiquement quand un nœud rejoint le cluster. `kube-proxy` et `calico-node` sont des DaemonSets.

---

## 5. Exercice

1. Supprimez le ReplicaSet avec `--cascade=orphan`. Que deviennent ses Pods ?
2. Modifiez l'image du ReplicaSet en `nginx:1.27-alpine` (`kubectl edit rs site`). Les Pods existants changent-ils ? Que faut-il faire ? Quel objet automatise cela (LAB 12) ?
3. Retirez la toleration du DaemonSet et réappliquez. Combien de Pods ?

---

## 6. Nettoyage

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl delete namespace lab08
kubectl config set-context --current --namespace=default
```

---

## À retenir

| Contrôleur | Garantit | Exemple |
|---|---|---|
| ReplicaSet | N copies identiques, n'importe où | Rarement direct : géré par un Deployment |
| DaemonSet | 1 copie par nœud éligible | Agents : logs, monitoring, réseau |
| Selector | Définit les Pods possédés | Changer un label = sortir du contrôleur |
