<h1 align="center">LAB 07 — Labels, selectors, annotations et taints</h1>

<p align="center"><em>Dans Kubernetes, les objets se désignent par leurs étiquettes. Apprenez à étiqueter, à sélectionner, puis à attirer ou repousser des Pods sur des nœuds.</em></p>

## Objectifs

À la fin de ce lab, vous saurez :

- poser, modifier et retirer des labels ;
- sélectionner des objets par égalité ou par ensemble ;
- distinguer un label d'une annotation ;
- placer un Pod sur un nœud choisi (`nodeSelector`, affinité) ;
- réserver un nœud avec une taint et une toleration.

---

## 1. Mise en situation

Le nœud minikube-m03 dispose d'un disque SSD : les applications de base de données doivent y être placées. Le nœud minikube-m02 sera bientôt réservé à l'équipe « data ». Vous allez piloter le placement des Pods sans jamais citer un nom de Pod.

---

## 2. Notions théoriques

### 2.1 Labels et selectors

Un **label** est une paire `clé=valeur` collée sur un objet : `app=front`, `env=prod`, `version=1.2`. Il ne change rien au fonctionnement de l'objet ; il sert à le **retrouver**. Un **selector** est une requête sur les labels : « tous les objets qui ont `env=prod` ».

![Un selector désigne un groupe d'objets par leurs labels](img/lab07-fig1.svg)

C'est le mécanisme de liaison de tout Kubernetes : un Service trouve ses Pods, un Deployment ses réplicas, une NetworkPolicy ses cibles, **toujours par un selector**. Changer un label, c'est donc changer l'appartenance d'un objet à un groupe.

| Type de selector | Exemple | Sens |
|---|---|---|
| Égalité | `env=prod`, `env!=dev` | Valeur exacte, ou différente |
| Ensemble | `app in (front,api)`, `!version` | Valeur dans une liste, label absent |

### 2.2 Choisir le nœud d'un Pod

Par défaut, le **scheduler** choisit seul le nœud de chaque Pod, selon les ressources libres. On peut l'orienter de deux manières, à partir des **labels des nœuds** :

| Mécanisme | Force | Exemple |
|---|---|---|
| `nodeSelector` | Exigence : sinon `Pending` | « uniquement sur un nœud `disque=ssd` » |
| `nodeAffinity` required | Exigence, avec opérateurs (`In`, `NotIn`, `Exists`) | « sur un nœud de la zone a ou b » |
| `nodeAffinity` preferred | Préférence pondérée | « de préférence SSD, sinon ailleurs » |

Ces mécanismes **attirent** un Pod vers des nœuds. Le mécanisme inverse, qui **repousse** les Pods d'un nœud, est la taint.

### 2.3 Taints et tolerations

Une **taint** est posée sur un **nœud** : elle repousse tous les Pods, sauf ceux qui portent la **toleration** correspondante. C'est ainsi qu'on réserve des nœuds (GPU, équipe dédiée) ou qu'on protège le control plane.

![La taint refuse les Pods sans toleration ; la toleration ouvre l'accès, le nodeSelector y dirige](img/lab07-fig2.svg)

Une toleration est un **laissez-passer**, pas une destination : elle autorise un nœud sans y attirer le Pod. Pour un nœud dédié, on combine les deux : **taint + toleration** pour réserver, **nodeSelector ou affinité** pour diriger.

---

## 3. Énoncé

Dans un namespace dédié `lab07` :

1. Créez quatre Pods étiquetés selon deux dimensions, `app` et `env`, et sélectionnez-les par égalité puis par ensemble.
2. Modifiez, ajoutez et retirez des labels, puis documentez un Pod avec des annotations.
3. Étiquetez `minikube-m03` comme nœud à disque SSD et placez-y un Pod avec un `nodeSelector`.
4. Réservez `minikube-m02` à l'équipe « data » avec une taint, puis placez-y un Pod qui la tolère.

---

## 4. Réalisation pas à pas

### Étape 1 — Préparer l'espace de travail

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl create namespace lab07
kubectl config set-context --current --namespace=lab07
mkdir -p ~/lab07 && cd ~/lab07
```

### Étape 2 — Sélectionner par labels

Créez quatre Pods étiquetés avec deux dimensions, `app` et `env` :

$\color{#0969da}{\textsf{Commandes}}$

```bash
for p in front:prod front:dev api:prod api:dev; do
  kubectl run ${p%:*}-${p#*:} --image=nginx:1.28-alpine --labels="app=${p%:*},env=${p#*:}"
done
kubectl get pods --show-labels
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME         READY   STATUS    RESTARTS   AGE   LABELS
api-dev      1/1     Running   0          5s    app=api,env=dev
api-prod     1/1     Running   0          5s    app=api,env=prod
front-dev    1/1     Running   0          6s    app=front,env=dev
front-prod   1/1     Running   0          6s    app=front,env=prod
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl get pods -l env=prod                       # égalité
kubectl get pods -l 'app in (front,api),env!=dev'  # ensemble et différence
kubectl get pods -L app,env                        # labels en colonnes
```

> **Info** — Les labels sont ce qui relie les objets : un Service trouve ses Pods, un Deployment ses réplicas, une NetworkPolicy ses cibles **par un selector**, jamais par un nom.

### Étape 3 — Modifier labels et annotations

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl label pod front-dev env=staging --overwrite   # modifier
kubectl label pod front-dev version=1.2               # ajouter
kubectl label pod front-dev version-                  # retirer (tiret final)
kubectl annotate pod front-prod responsable="equipe-web@exemple.fr" ticket="CHG-1042"
kubectl get pod front-prod -o jsonpath='{.metadata.annotations}{"\n"}'
```

|  | Label | Annotation |
|---|---|---|
| Sert à | Sélectionner des objets | Documenter des objets |
| Utilisé par | Services, contrôleurs, scheduler | Humains, outils (Ingress, monitoring) |
| Taille | Courte (63 caractères) | Libre (jusqu'à 256 Ko) |

### Étape 4 — Placer un Pod sur un nœud

Étiquetez `minikube-m03` comme nœud à disque SSD, puis demandez ce critère dans le Pod :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl label node minikube-m03 disque=ssd
kubectl get nodes -L disque
```

$\color{#8250df}{\textsf{Fichier}}$ [`pod-ssd.yaml`](manifestes/pod-ssd.yaml)

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: base-ssd
spec:
  nodeSelector:                 # uniquement sur un nœud portant ce label
    disque: ssd
  containers:
    - name: web
      image: nginx:1.28-alpine
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f pod-ssd.yaml
kubectl get pod base-ssd -o wide
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME       READY   STATUS    RESTARTS   AGE   IP              NODE
base-ssd   1/1     Running   0          6s    10.244.126.7    minikube-m03
```

Demandez maintenant un label qu'aucun nœud ne porte :

```bash
kubectl run perdu --image=nginx:1.28-alpine --overrides='{"spec":{"nodeSelector":{"disque":"nvme"}}}'
```

Le Pod reste à l'état `Pending` ; la commande `kubectl describe pod perdu` affiche un message similaire à :

```text
0/3 nodes are available: ... didn't match Pod's node affinity/selector
```

> **Astuce** — `nodeSelector` est une **exigence** : le Pod doit obligatoirement être placé sur un nœud possédant le label demandé. Si aucun nœud ne correspond, le Pod reste en attente.
>
> Pour exprimer une simple **préférence**, utilisez `affinity.nodeAffinity.preferredDuringSchedulingIgnoredDuringExecution`. Kubernetes privilégiera alors les nœuds correspondant au critère, mais pourra choisir un autre nœud si nécessaire.

**Exemple :** supposons que le cluster possède trois workers :
- `worker-1` avec le label `disque=ssd`.
- `worker-2` avec le label `disque=hdd`.
- `worker-3` avec le label `disque=hdd`.

On souhaite privilégier `worker-1`, sans obliger Kubernetes à utiliser exclusivement ce nœud.

fichier `pod-affinity.yaml` :

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: nginx-affinity
spec:
  containers:
    - name: nginx
      image: nginx:1.28-alpine

  affinity:
    nodeAffinity:
      preferredDuringSchedulingIgnoredDuringExecution:
        - weight: 100 # représente le poids accordé à une préférence de placement de 1 à 100
          preference:
            matchExpressions:
              - key: disque
                operator: In
                values:
                  - ssd
```

Si `worker-1` est disponible, Kubernetes privilégiera ce nœud puisqu'il possède le label `disque=ssd`. Si ce nœud n'est pas disponible, le scheduler pourra placer le Pod sur `worker-2` ou `worker-3`.

**À retenir :**
- `nodeSelector` : le nœud doit obligatoirement respecter le critère.
- `preferredDuringSchedulingIgnoredDuringExecution` : le nœud correspondant au critère est privilégié, mais ce n'est pas une obligation.

**Remarque pédagogique** : `IgnoredDuringExecution` signifie que si un nœud perd le label correspondant après la planification du Pod, Kubernetes ne déplace pas automatiquement ce Pod vers un autre nœud

### Étape 5 — Réserver un nœud : taints et tolerations

Une **taint** repousse les Pods d'un nœud ; seuls ceux qui la **tolèrent** peuvent y être placés. Le control plane en porte déjà une, posée au LAB 02 :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl describe node minikube | grep Taints
kubectl taint node minikube-m02 equipe=data:NoSchedule
kubectl create deployment flotte --image=nginx:1.28-alpine --replicas=4
kubectl get pods -l app=flotte -o wide
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
Taints:             node-role.kubernetes.io/control-plane:NoSchedule
NAME                      READY   STATUS    NODE
flotte-6d9f7c8b7f-2kq8p   1/1     Running   minikube-m03
flotte-6d9f7c8b7f-7xw5m   1/1     Running   minikube-m03
...
```

Tous les nouveaux Pods vont sur `minikube-m03`. Un Pod de l'équipe data tolère la taint **et** demande le nœud :

$\color{#8250df}{\textsf{Fichier}}$ [`pod-data.yaml`](manifestes/pod-data.yaml)

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: analyse
spec:
  tolerations:                  # autorise le nœud teinté…
    - key: equipe               # clé de la teinte (taint) tolérée
      operator: Equal           # Equal : clé et valeur identiques (Exists : clé seule)
      value: data               # valeur de la teinte
      effect: NoSchedule        # effet toléré
  nodeSelector:                 # …et le demande explicitement
    kubernetes.io/hostname: minikube-m02   # label posé automatiquement sur chaque nœud
  containers:
    - name: web
      image: nginx:1.28-alpine
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f pod-data.yaml
kubectl get pod analyse -o wide
```

> **Attention** — Une toleration **autorise** un nœud, elle n'y **attire** pas. Sans le `nodeSelector`, le Pod `analyse` pourrait aller sur `minikube-m03`. Taint + toleration + affinité : c'est la combinaison complète d'un nœud dédié.

**À retenir **
- Taint : repousse les Pods qui ne sont pas autorisés.
- Toleration : permet à un Pod de supporter cette restriction.
- nodeSelector : impose le choix du nœud.

| Effet | Sur les nouveaux Pods | Sur les Pods déjà présents |
|---|---|---|
| `NoSchedule` | Refusés | Restent |
| `PreferNoSchedule` | Évités si possible | Restent |
| `NoExecute` | Refusés | Expulsés |

---

## 5. Exercice

1. Combien de Pods `flotte` passent sur `minikube-m02` si vous retirez la taint ? Pourquoi ?
2. Écrivez un Pod `cache` qui **préfère** les nœuds `disque=ssd` sans l'exiger.
3. Quel effet de taint utiliseriez-vous pour vider un nœud de ses Pods ? Quelle commande d'exploitation fait cela proprement (LAB 17) ?

---

## 6. Nettoyage

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl taint node minikube-m02 equipe=data:NoSchedule-      # le tiret final retire la taint
kubectl label node minikube-m03 disque-
kubectl delete namespace lab07
kubectl config set-context --current --namespace=default
```

> **Attention** — Les labels et taints des **nœuds** ne sont pas supprimés avec le namespace : n'oubliez pas les deux premières lignes, sinon les labs suivants seront perturbés.

---

## À retenir

| Besoin | Mécanisme |
|---|---|
| Désigner un groupe d'objets | label + selector |
| Documenter un objet | annotation |
| Exiger / préférer un nœud | `nodeSelector` / `nodeAffinity` préférée |
| Réserver un nœud | taint + toleration (+ affinité) |
