<h1 align="center">LAB 14 — StatefulSet, Jobs et CronJobs</h1>

<p align="center"><em>Des Pods qui ont un nom, une mémoire et une place dans le groupe, puis des traitements qui doivent se terminer, une fois ou à intervalles réguliers.</em></p>

## Objectifs

À la fin de ce lab, vous saurez :

- expliquer ce qu'un StatefulSet garantit de plus qu'un Deployment ;
- utiliser l'identité réseau stable d'un Pod (Service headless) ;
- donner à chaque réplica son propre volume (`volumeClaimTemplates`) ;
- lancer un traitement ponctuel (Job) et planifié (CronJob), et gérer ses échecs.

---

## 1. Mise en situation

L'équipe données déploie un cluster de trois nœuds de cache : chaque membre doit garder **son nom** et **ses données** même s'il est recréé. Elle a aussi besoin d'un calcul ponctuel et d'une sauvegarde toutes les minutes (pour le test).

---

## 2. Notions théoriques

### 2.1 Applications avec ou sans état

Un serveur Web est **sans état** : ses réplicas sont interchangeables, on peut en tuer un, le remplacer par n'importe quel autre. Une base de données ou un cluster de cache est **avec état** : chaque membre a un rôle (primaire, secondaire), une identité connue des autres et **ses propres données**. 

Un StatefulSet est un objet Kubernetes qui permet de gérer des applications qui ont besoin d'une identité stable et/ou d'un stockage persistant.

Contrairement à un Deployment, les Pods d'un StatefulSet possèdent :
- Un nom stable et prévisible.
- Une identité réseau stable.
- Un volume persistant propre à chaque Pod.
- Un ordre de création et de suppression.

![Un StatefulSet : un nom stable, un DNS par Pod, un volume par Pod](img/lab14-fig1.png)

| Garantie | Comment |
|---|---|
| Nom stable | `cache-0`, `cache-1`, `cache-2`, conservés après recréation |
| Adresse stable | Service headless (`clusterIP: None`) : un nom DNS par Pod |
| Stockage propre | `volumeClaimTemplates` : un PVC par Pod, rattaché à son nom |
| Ordre | Création 0 → N, suppression N → 0, un Pod à la fois |

### 2.2 Job et CronJob

Les contrôleurs vus jusqu'ici maintiennent des Pods **en marche permanente**. Un **Job** fait l'inverse : il lance des Pods jusqu'à obtenir un nombre de **réussites** (`completions`), éventuellement en parallèle, en relançant ceux qui échouent (`backoffLimit`). Un **CronJob** crée un Job selon un **planning** au format cron.

![Un Job qui attend trois réussites, deux à la fois ; un CronJob qui crée un Job chaque minute](img/lab14-fig2.svg)

| Usage | Objet |
|---|---|
| Migration de schéma, import de données, calcul ponctuel | Job |
| Sauvegarde nocturne, rapport quotidien, purge | CronJob |

---

## 3. Énoncé

Dans un namespace dédié `lab14` :

1. Créez un StatefulSet `cache` de trois Pods nginx, avec son Service headless et un volume par Pod.
2. Vérifiez l'identité de chaque Pod : nom DNS propre, données propres, conservés après la recréation d'un Pod.
3. Réduisez le StatefulSet à un Pod et observez l'ordre des suppressions et le sort des volumes.
4. Lancez un Job `calcul-pi` qui attend trois réussites, deux à la fois, puis un Job qui échoue.
5. Planifiez une sauvegarde chaque minute avec un CronJob.

---

## 4. Réalisation pas à pas

### Étape 1 — Préparer l'espace de travail

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl create namespace lab14
kubectl config set-context --current --namespace=lab14
mkdir -p ~/lab14 && cd ~/lab14
kubectl get storageclass            # local-path (default) doit exister (LAB 13)
```

### Étape 2 — Créer un StatefulSet

$\color{#8250df}{\textsf{Fichier}}$ [`statefulset.yaml`](manifestes/statefulset.yaml)

```yaml
apiVersion: v1
kind: Service
metadata:
  name: cache
spec:
  clusterIP: None                   # Service headless : pas d'IP virtuelle, un nom DNS par Pod
  selector:
    app: cache
  ports:
    - port: 80
---
apiVersion: apps/v1
kind: StatefulSet                   # Pods à identité stable et ordonnée : cache-0, cache-1, cache-2
metadata:
  name: cache
spec:
  serviceName: cache                # Service headless associé
  replicas: 3
  selector:
    matchLabels:
      app: cache
  template:
    metadata:
      labels:
        app: cache
    spec:
      containers:
        - name: nginx
          image: nginx:1.28-alpine
          volumeMounts:
            - name: data
              mountPath: /usr/share/nginx/html
  volumeClaimTemplates:             # un PVC par Pod : data-cache-0, data-cache-1…
    - metadata:
        name: data
      spec:
        accessModes: [ReadWriteOnce]
        resources:
          requests:
            storage: 100Mi
```

Suivez la création dans un second terminal (`kubectl get pods -n lab14 -w`), puis :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f statefulset.yaml
kubectl get pods,pvc -l app=cache
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME          READY   STATUS    RESTARTS   AGE
pod/cache-0   1/1     Running   0          30s
pod/cache-1   1/1     Running   0          20s
pod/cache-2   1/1     Running   0          10s
NAME                                 STATUS   VOLUME          CAPACITY   ACCESS MODES
persistentvolumeclaim/data-cache-0   Bound    pvc-3f2a…       100Mi      RWO
persistentvolumeclaim/data-cache-1   Bound    pvc-8b71…       100Mi      RWO
persistentvolumeclaim/data-cache-2   Bound    pvc-c09e…       100Mi      RWO
```

Les Pods sont créés **dans l'ordre**, `cache-0` d'abord, chacun attendant que le précédent soit prêt.

### Étape 3 — Identité réseau et identité de stockage
Dans Kubernetes, un StatefulSet garantit à chaque Pod deux identités importantes : une identité réseau stable et une identité de stockage stable.

Chaque Pod écrit son nom dans son propre volume :

$\color{#0969da}{\textsf{Commandes}}$

```bash
for i in 0 1 2; do kubectl exec cache-$i -- sh -c 'echo "Je suis $(hostname)" > /usr/share/nginx/html/index.html'; done
kubectl run client --image=busybox:1.36 --rm -it --restart=Never -- sh -c \
  'nslookup cache | grep Address; wget -qO- http://cache-1.cache'
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
Address: 10.244.194.80
Address: 10.244.126.31
Address: 10.244.194.81
Je suis cache-1
```

Supprimez maintenant `cache-1` :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl delete pod cache-1
kubectl wait --for=condition=Ready pod/cache-1 --timeout=60s
kubectl exec cache-1 -- cat /usr/share/nginx/html/index.html
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
Je suis cache-1
```

Le Pod recréé porte **le même nom**, répond au **même nom DNS** (`cache-1.cache`) et retrouve **son** volume `data-cache-1`.

|  | Deployment | StatefulSet |
|---|---|---|
| Nom des Pods | Aléatoire (`web-7c9d…-x2kq`) | Ordinal stable (`cache-0`, `cache-1`) |
| DNS | Un nom pour le Service | Un nom par Pod via le Service headless |
| Volumes | Partagés par tous les réplicas | Un PVC par Pod, conservé |
| Ordre | Aucun | Création 0→N, suppression N→0 |

### Étape 4 — Mise à l'échelle ordonnée

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl scale statefulset cache --replicas=1
kubectl get pods,pvc -l app=cache
```

Les Pods `cache-2` puis `cache-1` sont supprimés, dans cet ordre. Leurs PVC **restent** : si vous remontez à 3, chaque Pod retrouvera ses données.

> **Attention** — Supprimer un StatefulSet ne supprime pas ses PVC, par sécurité. Pensez à les supprimer explicitement quand les données ne sont plus utiles (ou réglez `persistentVolumeClaimRetentionPolicy`).

### Étape 5 — Job : un traitement qui se termine
Dans Kubernetes, Job et CronJob permettent d'exécuter des tâches ponctuelles ou périodiques, contrairement aux Deployments qui maintiennent des applications en fonctionnement permanent.

Un Job permet d'exécuter un ou plusieurs Pods jusqu'à ce qu'une tâche soit terminée avec succès.

$\color{#8250df}{\textsf{Fichier}}$ [`job.yaml`](manifestes/job.yaml)

```yaml
apiVersion: batch/v1                # groupe d'API des traitements (Job, CronJob)
kind: Job                           # exécute des Pods jusqu'à leur réussite, puis s'arrête
metadata:
  name: calcul-pi
spec:
  completions: 3                    # 3 exécutions réussies attendues
  parallelism: 2                    # 2 à la fois
  backoffLimit: 2                   # 2 nouvelles tentatives en cas d'échec
  ttlSecondsAfterFinished: 600      # nettoyage automatique 10 min après la fin
  template:                         # pas de selector : le Job le génère lui-même
    spec:
      restartPolicy: Never
      containers:
        - name: pi
          image: busybox:1.36
          command: ["sh", "-c", "echo \"Pod $HOSTNAME : calcul…\"; sleep 5; echo 'pi = 3.14159'"]
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f job.yaml
kubectl get job calcul-pi -w          # Ctrl+C quand COMPLETIONS = 3/3
kubectl logs -l job-name=calcul-pi --prefix
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME        STATUS     COMPLETIONS   DURATION   AGE
calcul-pi   Running    0/3           3s         3s
calcul-pi   Running    2/3           8s         8s
calcul-pi   Complete   3/3           14s        14s
```

Un Job en échec est retenté jusqu'à `backoffLimit`. Testez-le : `kubectl create job echec --image=busybox:1.36 -- sh -c 'exit 1'`, puis `kubectl get pods -l job-name=echec` et `kubectl describe job echec | tail -3` (`BackoffLimitExceeded`).

### Étape 6 — CronJob : un traitement planifié

$\color{#8250df}{\textsf{Fichier}}$ [`cronjob.yaml`](manifestes/cronjob.yaml)

```yaml
apiVersion: batch/v1
kind: CronJob                       # crée un Job selon un planning
metadata:
  name: sauvegarde
spec:
  schedule: "*/1 * * * *"           # chaque minute (syntaxe cron)
  timeZone: Africa/Tunis            # fuseau horaire du planning
  concurrencyPolicy: Forbid         # pas de nouvelle exécution si la précédente tourne
  successfulJobsHistoryLimit: 3     # Jobs réussis conservés
  failedJobsHistoryLimit: 1         # Jobs en échec conservés
  jobTemplate:                      # modèle du Job ; son spec est celui d'un Job
    spec:
      template:
        spec:
          restartPolicy: OnFailure  # OnFailure : relance le conteneur dans le même Pod en cas d'échec
          containers:
            - name: sauvegarde
              image: busybox:1.36
              command: ["sh", "-c", "echo \"Sauvegarde du $(date '+%F %T')\""]
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f cronjob.yaml
sleep 130; kubectl get cronjob,jobs
kubectl create job sauvegarde-manuelle --from=cronjob/sauvegarde    # exécution immédiate
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME                       SCHEDULE      TIMEZONE       SUSPEND   ACTIVE   LAST SCHEDULE
cronjob.batch/sauvegarde   */1 * * * *   Africa/Tunis   False     0        25s
NAME                            STATUS     COMPLETIONS   DURATION   AGE
job.batch/sauvegarde-29400562   Complete   1/1           4s         85s
job.batch/sauvegarde-29400563   Complete   1/1           4s         25s
```

---

## 5. Exercice

1. Écrivez un CronJob `rapport` qui s'exécute du lundi au vendredi à 7 h 30 et affiche le nombre de fichiers de `/etc`.
2. Suspendez `sauvegarde` sans le supprimer.
3. Pour une base de données en production, pourquoi préférer un **opérateur** (CloudNativePG, MySQL Operator…) à un StatefulSet écrit à la main ?

---

## 6. Nettoyage

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl delete namespace lab14            # supprime aussi les PVC du namespace
kubectl config set-context --current --namespace=default
```

---

## À retenir

| Objet | Pour |
|---|---|
| StatefulSet + Service headless | Applications avec identité et données propres à chaque réplica |
| `volumeClaimTemplates` | Un PVC par Pod, conservé au-delà du Pod |
| Job | Un traitement qui doit se terminer (N fois, avec reprise) |
| CronJob | Un Job planifié |
