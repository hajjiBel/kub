<h1 align="center">LAB 16 — Ressources, quotas et autoscaling</h1>

<p align="center"><em>Un cluster est une ressource partagée. Combien chaque conteneur réserve-t-il ? Combien une équipe peut-elle consommer ? Et comment suivre la charge automatiquement ?</em></p>

---

# Objectifs pédagogiques

À la fin de ce laboratoire, vous serez capable de :

- mesurer la consommation des nœuds et des Pods ;
- distinguer `requests` (réservation) et `limits` (plafond) ;
- reconnaître un conteneur tué pour dépassement mémoire (`OOMKilled`) ;
- encadrer un namespace avec LimitRange et ResourceQuota ;
- adapter automatiquement le nombre de Pods à la charge (HPA).

# 1. Mise en situation

Le site d'une campagne publicitaire va recevoir des pics imprévisibles. Il doit passer de 1 à 6 Pods selon la charge CPU, sans qu'une équipe voisine puisse saturer le cluster.

# 2. Notions théoriques

## 2.1 Requests et limits

Chaque conteneur peut déclarer deux valeurs par ressource (CPU en millicœurs `m`, mémoire en `Mi` / `Gi`) :

- la **request** est une **réservation** : le scheduler ne place le Pod que sur un nœud où la somme des requests tient dans la capacité ;
- la **limit** est un **plafond** appliqué par le noyau Linux.

![Le scheduler raisonne en requests ; le noyau applique les limits](img/lab16-fig1.svg)

| Champ | Utilisé par | Effet |
|---|---|---|
| `requests.cpu` / `memory` | Le scheduler | Réservation : le Pod n'est placé que sur un nœud qui a cette capacité libre |
| `limits.cpu` | Le noyau | Au-delà, le conteneur est ralenti (throttling) |
| `limits.memory` | Le noyau | Au-delà, le conteneur est tué (`OOMKilled`) |

Un nœud peut être « plein » au sens du scheduler alors que son CPU réel est peu utilisé : des requests trop généreuses gaspillent le cluster, des requests trop faibles le surchargent. On les règle à partir des mesures de `kubectl top`.

## 2.2 Gouverner un namespace partagé

| Objet | S'applique à | Effet |
|---|---|---|
| LimitRange | Chaque conteneur créé | Valeurs par défaut et minimum / maximum autorisés |
| ResourceQuota | Le namespace entier | Budget total : CPU, mémoire, nombre de Pods, de PVC, de Services… |

Les deux se complètent : le quota impose que chaque Pod déclare ses ressources, le LimitRange les fournit quand le développeur les oublie.

## 2.3 L'autoscaling horizontal

Le **HorizontalPodAutoscaler** (HPA) ajuste le nombre de réplicas d'un Deployment à une métrique, le plus souvent l'**utilisation CPU exprimée en pourcentage de la request**. Il lit les mesures de metrics-server et modifie `replicas`, que le Deployment applique.

![La chaîne de l'autoscaling : mesure, agrégation, décision, mise à l'échelle](img/lab16-fig2.svg)

| Autoscaler | Ajuste | Fourni par |
|---|---|---|
| HPA | Le nombre de Pods | Kubernetes |
| VPA | Les requests et limits des Pods | Projet complémentaire |
| Cluster Autoscaler / Karpenter | Le nombre de nœuds | Le fournisseur cloud |

# 3. Énoncé

Sur le cluster, puis dans un namespace dédié `lab16` :

1. Installez metrics-server et mesurez la consommation des nœuds.
2. Créez un Pod qui dépasse sa limite mémoire et observez son arrêt par le noyau (`OOMKilled`).
3. Encadrez le namespace avec un LimitRange et un ResourceQuota, puis constatez le blocage d'un Deployment trop gourmand.
4. Déployez le site `campagne` avec un HorizontalPodAutoscaler et faites varier le nombre de Pods en générant de la charge.

# 4. Réalisation

## 4.1 Installer metrics-server

**Objectif** — Disposer des mesures de consommation des nœuds et des Pods.

**Commandes**

```bash
minikube addons enable metrics-server
kubectl -n kube-system rollout status deployment/metrics-server

# Laisser le temps de collecter les premières mesures
sleep 30; kubectl top nodes
```

**Résultat attendu**

```text
NAME           CPU(cores)   CPU(%)   MEMORY(bytes)   MEMORY(%)
minikube       240m         12%      1050Mi          52%
minikube-m02   85m          4%       610Mi           30%
minikube-m03   70m          3%       580Mi           29%
```

> **Info** — metrics-server interroge le kubelet de chaque nœud et ne garde que les **dernières** valeurs : c'est une source pour `kubectl top` et l'autoscaling, pas un outil d'historique. Pour des courbes dans le temps, on utilise Prometheus (LAB 19).

## 4.2 Dépasser une limite mémoire

**Objectif** — Observer l'arrêt par le noyau d'un conteneur qui dépasse `limits.memory`.

### Fichier [`pod-gourmand.yaml`](manifestes/pod-gourmand.yaml)

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: gourmand
spec:
  containers:
    - name: stress
      image: polinux/stress                      # image utilisée dans la documentation Kubernetes
      command: ["stress"]
      args: ["--vm", "1", "--vm-bytes", "150M", "--vm-hang", "1"]
      resources:                                 # CPU et mémoire du conteneur
        requests: { cpu: 50m, memory: 64Mi }     # réservé : le scheduler place le Pod selon ces valeurs
        limits:   { cpu: 200m, memory: 100Mi }   # plafond ; 150 Mi demandés > 100 Mi autorisés
```

**Commandes**

```bash
# Namespace de travail et répertoire du lab
kubectl create namespace lab16
kubectl config set-context --current --namespace=lab16
mkdir -p ~/lab16 && cd ~/lab16

# Lancer le Pod et observer son arrêt
kubectl apply -f pod-gourmand.yaml
sleep 15; kubectl get pod gourmand
kubectl describe pod gourmand | grep -A3 "Last State"

# Supprimer le Pod
kubectl delete pod gourmand
```

**Résultat attendu**

```text
NAME       READY   STATUS      RESTARTS     AGE
gourmand   0/1     OOMKilled   2 (14s ago)  20s
    Last State:     Terminated
      Reason:       OOMKilled
      Exit Code:    137
```

**À retenir** — Le conteneur est tué par le noyau, puis redémarré en boucle (`CrashLoopBackOff`).

> **Info** — Les requests et limits déterminent la **classe QoS** du Pod : `Guaranteed` (requests = limits), `Burstable` (requests &lt; limits) ou `BestEffort` (rien). En cas de manque de mémoire sur un nœud, les `BestEffort` sont expulsés en premier.

## 4.3 Encadrer le namespace

**Objectif** — Fixer des valeurs par défaut et un budget, puis constater le blocage d'un Deployment trop gourmand.

### Fichier [`gouvernance.yaml`](manifestes/gouvernance.yaml)

```yaml
apiVersion: v1
kind: LimitRange                                    # valeurs par défaut et bornes par conteneur
metadata:
  name: valeurs-par-defaut
spec:
  limits:                                           # liste des règles
    - type: Container                               # règle appliquée à chaque conteneur
      defaultRequest: { cpu: 100m, memory: 64Mi }   # si le conteneur n'indique rien
      default:        { cpu: 300m, memory: 128Mi }  # limits par défaut
      max:            { cpu: "1",  memory: 512Mi }  # limite maximale acceptée
---
apiVersion: v1
kind: ResourceQuota                                 # budget total du namespace
metadata:
  name: budget-equipe
spec:
  hard:                                             # plafonds à ne pas dépasser
    requests.cpu: "1"                               # somme des requests CPU
    requests.memory: 1Gi                            # somme des requests mémoire
    limits.memory: 2Gi                              # somme des limits mémoire
    pods: "8"                                       # nombre maximal de Pods
```

**Commandes**

```bash
kubectl apply -f gouvernance.yaml

# Demander 12 réplicas sans indiquer de ressources
kubectl create deployment test --image=nginx:1.28-alpine --replicas=12
sleep 5; kubectl get deploy test

# Consommation du quota et événements de refus
kubectl describe quota budget-equipe
kubectl get events --field-selector reason=FailedCreate | tail -2

# Supprimer le test
kubectl delete deployment test
```

**Résultat attendu**

```text
NAME   READY   UP-TO-DATE   AVAILABLE   AGE
test   8/12    8            8           6s
Resource         Used    Hard
--------         ----    ----
pods             8       8
requests.cpu     800m    1
requests.memory  512Mi   1Gi
... exceeded quota: budget-equipe, requested: pods=1, used: pods=8, limited: pods=8
```

**À retenir** — Le LimitRange a ajouté `100m` / `64Mi` à chaque conteneur ; le quota bloque le 9ᵉ Pod.

## 4.4 Autoscaling horizontal (HPA)

**Objectif** — Faire varier automatiquement le nombre de Pods du site `campagne` selon la charge CPU. L'image `hpa-example` exécute un calcul coûteux à chaque requête.

### Fichier [`campagne.yaml`](manifestes/campagne.yaml)

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: campagne
spec:
  replicas: 1
  selector:
    matchLabels: { app: campagne }
  template:
    metadata:
      labels: { app: campagne }
    spec:
      containers:
        - name: php
          image: registry.k8s.io/hpa-example
          ports:
            - containerPort: 80
          resources:
            requests: { cpu: 200m }          # l'HPA calcule un pourcentage de cette valeur
            limits:   { cpu: 500m }
---
apiVersion: v1
kind: Service
metadata:
  name: campagne
spec:
  selector: { app: campagne }
  ports:
    - port: 80
---
apiVersion: autoscaling/v2                   # groupe d'API de l'autoscaling
kind: HorizontalPodAutoscaler                # ajuste replicas selon une métrique
metadata:
  name: campagne
spec:
  scaleTargetRef:                            # objet mis à l'échelle
    apiVersion: apps/v1
    kind: Deployment
    name: campagne
  minReplicas: 1                             # plancher
  maxReplicas: 6                             # plafond
  metrics:                                   # métriques surveillées
    - type: Resource                         # CPU/mémoire fournies par metrics-server
      resource:                              # ressource observée
        name: cpu
        target:                              # valeur visée
          type: Utilization                  # en pourcentage des requests
          averageUtilization: 50             # viser 50 % des requests CPU
```

**Commandes**

```bash
# Terminal 1 : déployer
kubectl apply -f campagne.yaml

# Terminal 2 : suivre l'HPA (laisser tourner)
kubectl get hpa campagne -w

# Terminal 1 : générer de la charge
kubectl run charge --image=busybox:1.36 -- sh -c "while true; do wget -q -O- http://campagne > /dev/null; done"

# Terminal 1 : arrêter la charge après observation de la montée
kubectl delete pod charge
```

**Résultat attendu**

```text
NAME       REFERENCE             TARGETS        MINPODS   MAXPODS   REPLICAS   AGE
campagne   Deployment/campagne   cpu: 0%/50%    1         6         1          40s
campagne   Deployment/campagne   cpu: 248%/50%  1         6         1          75s
campagne   Deployment/campagne   cpu: 248%/50%  1         6         4          90s
campagne   Deployment/campagne   cpu: 61%/50%   1         6         5          2m
```

**À retenir** — Environ **5 minutes** après l'arrêt de la charge, l'HPA revient à 1 réplica : la descente est volontairement lente pour éviter les oscillations.

> **Attention** — Sans `requests.cpu`, l'HPA affiche `<unknown>` et ne fait rien : le pourcentage n'a pas de base de calcul. Et l'HPA ajoute des Pods, pas des nœuds : au-delà de la capacité du cluster, les Pods restent `Pending` (c'est le rôle du Cluster Autoscaler sur cloud).

# 5. Exercice

1. Quelle classe QoS aurait un Pod avec `requests` = `limits` pour la CPU et la mémoire ? Pourquoi est-ce recommandé pour une base de données ?
2. Modifiez l'HPA pour que la descente commence après 60 s (`behavior.scaleDown.stabilizationWindowSeconds`).
3. Le quota `pods: "8"` empêcherait-il l'HPA d'atteindre 6 réplicas dans `lab16` ? Faites le calcul avec `requests.cpu`.

# 6. Nettoyage

**Objectif** — Supprimer les ressources du lab et revenir au namespace `default`.

**Commandes**

```bash
kubectl delete namespace lab16
kubectl config set-context --current --namespace=default
```

**À retenir** — Conservez metrics-server : il sert au LAB 17 et à `kubectl top`.

# 7. Synthèse

| Mécanisme | Rôle |
|---|---|
| requests | Réserver : sert au placement et au calcul de l'HPA |
| limits | Plafonner : CPU ralenti, mémoire → `OOMKilled` |
| LimitRange / ResourceQuota | Valeurs par défaut / budget d'un namespace |
| HPA | Ajuster le nombre de Pods à une métrique |
