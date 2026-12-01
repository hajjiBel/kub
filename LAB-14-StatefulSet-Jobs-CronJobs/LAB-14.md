<h1 align="center">LAB 14 — StatefulSet, Jobs et CronJobs</h1>

<p align="center"><em>Gérer des applications qui conservent leur identité et leurs données, puis exécuter des traitements ponctuels ou planifiés.</em></p>

---

# Objectifs pédagogiques

À la fin de ce laboratoire, vous serez capable de :

- distinguer une application **stateless** d'une application **stateful** ;
- expliquer pourquoi un Deployment ne répond pas toujours aux besoins d'une base de données ;
- déployer un StatefulSet et comprendre le rôle du Service Headless ;
- expliquer la différence entre l'identité réseau d'un Pod et son adresse IP ;
- créer un volume persistant individuel pour chaque Pod avec `volumeClaimTemplates` ;
- vérifier ce qui est conservé lorsqu'un Pod StatefulSet est supprimé ou recréé ;
- utiliser un Job pour exécuter un traitement jusqu'à sa réussite ;
- contrôler le nombre de réussites, le parallélisme et les tentatives d'un Job ;
- programmer des Jobs avec un CronJob et maîtriser les principales options de planification.

# 1. Mise en situation

Une équipe exploite un petit cluster de cache de trois membres. Chaque membre doit conserver :

- un nom qui ne change pas lorsqu'il est recréé ;
- une adresse DNS qui permet aux autres membres de le retrouver ;
- ses propres données, indépendantes de celles des autres membres.

L'équipe doit aussi exécuter deux traitements :

1. un calcul ponctuel à réaliser trois fois ;
2. une sauvegarde automatique toutes les minutes (uniquement pour les besoins du laboratoire).

| Besoin | Objet Kubernetes |
|---|---|
| Gérer des Pods avec une identité stable | StatefulSet |
| Exécuter un traitement jusqu'à sa réussite | Job |
| Créer automatiquement des Jobs selon un calendrier | CronJob |

# 2. Préparer l'environnement

## 2.1 Vérifier la classe de stockage

**Objectif** — Un StatefulSet peut demander un volume persistant par Pod. Une `StorageClass` décrit comment Kubernetes crée ces volumes dynamiquement.

**Prérequis** : cluster Kubernetes opérationnel, `kubectl` configuré, classe de stockage dynamique (par exemple `local-path`), accès Internet pour les images.

**Commandes**

```bash
kubectl get storageclass
```

**Résultat attendu**

```text
NAME                   PROVISIONER             RECLAIMPOLICY   VOLUMEBINDINGMODE
local-path (default)   rancher.io/local-path   Delete          WaitForFirstConsumer
```

**À retenir**

- Le nom `local-path` n'est pas obligatoire : il dépend de l'installation.
- Sans classe par défaut, préciser une `storageClassName` dans le manifeste ou configurer une classe avant de poursuivre.

> **Important :** un PVC en état `Pending` peut indiquer qu'aucune StorageClass adaptée n'est disponible, que le provisionneur ne fonctionne pas ou que le volume ne peut pas être créé. Examiner `kubectl describe pvc <nom>` avant de continuer.

## 2.2 Créer le namespace de travail

**Objectif** — Isoler les ressources du laboratoire dans le namespace `lab14` et en faire le namespace par défaut.

**Commandes**

```bash
# Créer le namespace et vérifier
kubectl create namespace lab14
kubectl get namespaces

# Cibler lab14 par défaut dans le contexte courant
# (ne crée pas de contexte, ne change pas de cluster)
kubectl config set-context --current --namespace=lab14
kubectl config view --minify

# Répertoire de travail
mkdir -p ~/lab14
cd ~/lab14
```

**À retenir** — Les commandes suivantes omettent `-n lab14`. Dans un autre terminal ou après un changement de contexte, vérifier avec `kubectl config view --minify` ou ajouter `-n lab14`.

# 3. StatefulSet : gérer des applications avec état

## 3.1 Stateless ou stateful ?

- **Stateless** : l'application ne dépend pas de données locales conservées dans un Pod. Plusieurs Pods Nginx servant le même site statique sont interchangeables : si `web-abc` disparaît, un autre Pod prend sa place.
- **Stateful** : chaque instance doit conserver une identité ou des données. Cas fréquents : bases de données, stockage distribué, files de messages, certains clusters de cache. Dans un cluster de base de données, un membre peut être primaire et les autres secondaires : ils doivent se reconnaître et retrouver leurs données.

## 3.2 Deployment ou StatefulSet ?

| Caractéristique | Deployment | StatefulSet |
|---|---|---|
| Nom des Pods | Généré, généralement différent après remplacement | Ordonné et stable : `cache-0`, `cache-1`, `cache-2` |
| Identité réseau individuelle | Pas garantie par défaut | DNS stable par Pod avec un Service Headless |
| Stockage individuel | À configurer séparément | Un PVC par Pod avec `volumeClaimTemplates` |
| Ordre de création/suppression | Pas de garantie d'ordre | Ordre contrôlé par défaut |
| Cas d'utilisation courant | API, serveurs Web stateless | Bases de données et systèmes distribués |



Un StatefulSet est un objet Kubernetes qui permet de gérer des applications qui ont besoin d'une identité stable et/ou d'un stockage persistant.

Contrairement à un Deployment, les Pods d'un StatefulSet possèdent :
- Un nom stable et prévisible.
- Une identité réseau stable.
- Un volume persistant propre à chaque Pod.
- Un ordre de création et de suppression.

![Un StatefulSet : un nom stable, un DNS par Pod, un volume par Pod](img/lab14-fig1.png)

> Le StatefulSet fournit l'identité, l'ordre et le stockage. La réplication des données, l'élection d'un primaire et la cohérence restent gérées par l'application ou par un opérateur spécialisé.

## 3.3 Les quatre notions à comprendre

**A. Nom stable** — Un StatefulSet `cache` à 3 réplicas crée `cache-0`, `cache-1`, `cache-2` (ordinal à partir de zéro). Si `cache-1` est supprimé, un nouvel objet Pod est recréé avec le même nom : même identité logique.

**B. Service Headless** — Service avec `clusterIP: None` : pas d'IP virtuelle, le DNS publie les adresses des Pods. Chaque Pod d'un StatefulSet obtient un nom DNS individuel :

```text
cache-0.cache.lab14.svc.cluster.local
```

| Partie | Signification |
|---|---|
| `cache-0` | Nom du Pod |
| `cache` | Nom du Service Headless |
| `lab14` | Namespace |
| `svc` | Domaine des Services Kubernetes |
| `cluster.local` | Domaine DNS habituel du cluster (personnalisable) |

Le nom DNS est stable, **l'adresse IP peut changer** après recréation : les applications doivent utiliser le nom DNS.

**C. PV, PVC, StorageClass** — Le système de fichiers d'un conteneur peut disparaître avec le Pod.

- **PV (PersistentVolume)** : volume de stockage disponible dans le cluster ;
- **PVC (PersistentVolumeClaim)** : demande de stockage formulée par une application ;
- **StorageClass** : décrit comment créer dynamiquement un volume pour un PVC.

Le Pod utilise le volume en montant le PVC dans un répertoire du conteneur.

**D. `volumeClaimTemplates`** — Modèle de PVC : un PVC distinct par Pod. Pour le StatefulSet `cache` et le modèle `data` : `data-cache-0`, `data-cache-1`, `data-cache-2`. Chaque Pod retrouve son PVC lorsqu'il est recréé.

> **Attention :** un PVC conservé n'est pas une sauvegarde. Il faut protéger le stockage, prévoir des sauvegardes et vérifier les politiques de rétention de la StorageClass et du PV.

## 3.4 Déployer le StatefulSet

**Objectif** — Créer le Service Headless et le StatefulSet dans un même fichier.

### Fichier [`statefulset.yaml`](manifestes/statefulset.yaml)

```yaml
# ---------------------------------------------------------
# 1) Service Headless : fournit un DNS stable à chaque Pod
# ---------------------------------------------------------
apiVersion: v1                  # API principale de Kubernetes
kind: Service
metadata:
  name: cache
spec:
  # None : pas de ClusterIP, le DNS publie les adresses individuelles des Pods.
  clusterIP: None
  selector:
    app: cache                  # Pods portant ce label
  ports:
    - name: http
      port: 80                  # port exposé par le Service
      targetPort: 80            # port du conteneur

---                             # début d'un nouvel objet dans le même fichier
# ---------------------------------------------------------
# 2) StatefulSet : crée et maintient les Pods cache-0, etc.
# ---------------------------------------------------------
apiVersion: apps/v1             # API des contrôleurs d'applications
kind: StatefulSet               # Pods à identité stable
metadata:
  name: cache
spec:
  serviceName: cache            # Service Headless qui fournit l'identité DNS
  replicas: 3                   # état souhaité : trois Pods
  selector:
    matchLabels:
      app: cache                # doit correspondre aux labels du template
  template:                     # modèle de chaque Pod
    metadata:
      labels:
        app: cache              # utilisé par le sélecteur du StatefulSet et du Service
    spec:
      containers:
        - name: nginx
          image: nginx:1.28-alpine
          ports:
            - name: http
              containerPort: 80
          volumeMounts:
            - name: data                       # volume issu de volumeClaimTemplates
              mountPath: /usr/share/nginx/html # page Web servie par Nginx
  volumeClaimTemplates:         # un PVC distinct par Pod : data-cache-0, data-cache-1…
    - metadata:
        name: data
      spec:
        accessModes:
          - ReadWriteOnce       # lecture-écriture par un seul nœud à la fois
                                # (pas nécessairement un seul Pod dans toutes les configurations)
        resources:
          requests:
            storage: 100Mi      # capacité demandée pour chaque PVC
```

**Commandes**

```bash
# Créer les objets (ou les rapprocher du fichier s'ils existent)
kubectl apply -f statefulset.yaml

# Dans un second terminal : suivre la création (-w = watch, Ctrl+C pour arrêter)
kubectl get pods -w

# Vérifier les objets
kubectl get statefulsets      # contrôleur et réplicas prêts
kubectl get pods -o wide      # Pods, état et adresse IP
kubectl get services          # Service Headless
kubectl get pvc               # une demande de stockage par Pod
kubectl get pv                # volumes associés aux demandes
```

**Résultat attendu** (valeurs et durées différentes sur votre cluster)

```text
NAME     READY   AGE
cache    3/3     1m

NAME       READY   STATUS    RESTARTS   AGE
cache-0    1/1     Running   0          1m
cache-1    1/1     Running   0          50s
cache-2    1/1     Running   0          40s

NAME             STATUS   VOLUME       CAPACITY   ACCESS MODES
data-cache-0     Bound    pvc-...      100Mi      RWO
data-cache-1     Bound    pvc-...      100Mi      RWO
data-cache-2     Bound    pvc-...      100Mi      RWO
```

**À retenir** — `Bound` : le PVC est associé à un PV. Un PVC resté `Pending` s'examine avec `kubectl describe pvc data-cache-0`.

<<<<<<< HEAD
## 3.5 Vérifier l'identité réseau
=======
### Étape 3 — Identité réseau et identité de stockage
Dans Kubernetes, un StatefulSet garantit à chaque Pod deux identités importantes : une identité réseau stable et une identité de stockage stable.
>>>>>>> 6ac40d7f0390104f616116edb62205e730b0fb5f

**Objectif** — Résoudre le nom DNS individuel de chaque Pod depuis un Pod client.

**Commandes**

```bash
# Pod client temporaire :
#   --restart=Never : Pod simple, pas un Deployment
#   --rm            : supprimé à la fin de la session
#   -it  ... -- sh  : terminal interactif avec un shell
kubectl run client \
  --image=busybox:1.36 \
  --restart=Never \
  --rm -it \
  -- sh
```

Dans le shell du client :

```sh
nslookup cache
nslookup cache-0.cache
nslookup cache-1.cache
nslookup cache-2.cache

# Requête HTTP vers cache-1 par son DNS stable
# (-q : sans progression, -O- : contenu vers la sortie standard)
wget -qO- http://cache-1.cache

exit
```

**Résultat attendu** — Chaque nom individuel se résout vers l'adresse du Pod correspondant. La sortie de `nslookup` peut varier selon la configuration DNS et la version de BusyBox.

**À retenir** — Le nom court `cache-1.cache` est résolu dans le namespace `lab14` ; le nom complet est `cache-1.cache.lab14.svc.cluster.local`.

## 3.6 Vérifier que chaque Pod possède ses propres données

**Objectif** — Écrire un contenu différent dans le volume de chaque Pod (monté sur `/usr/share/nginx/html`).

**Commandes**

```bash
# Écrire un fichier distinct dans chaque Pod
# (-- sépare les options de kubectl de la commande exécutée dans le conteneur)
for i in 0 1 2; do
  kubectl exec cache-$i -- sh -c \
    "echo Je suis cache-$i > /usr/share/nginx/html/index.html"
done

# Lire le contenu de chaque Pod
kubectl exec cache-0 -- cat /usr/share/nginx/html/index.html
kubectl exec cache-1 -- cat /usr/share/nginx/html/index.html
kubectl exec cache-2 -- cat /usr/share/nginx/html/index.html
```

**Résultat attendu**

```text
Je suis cache-0
Je suis cache-1
Je suis cache-2
```

**À retenir** — Chaque Pod possède son propre PVC, donc son propre espace de stockage.

## 3.7 Supprimer un Pod et observer sa recréation

**Objectif** — Vérifier que le Pod recréé garde son nom, son DNS et ses données.

**Commandes**

```bash
# Supprime le Pod, pas le StatefulSet : le contrôleur recrée cache-1
kubectl delete pod cache-1

# Attendre la condition Ready (deux minutes au maximum)
kubectl wait --for=condition=Ready pod/cache-1 --timeout=120s

# Vérifier le contenu conservé
kubectl exec cache-1 -- cat /usr/share/nginx/html/index.html
```

**Résultat attendu**

```text
Je suis cache-1
```

**À retenir**

1. Le Pod supprimé a été recréé par le StatefulSet.
2. Son nom est resté `cache-1`.
3. Son nom DNS individuel reste le même.
4. Le StatefulSet a rattaché le PVC `data-cache-1`.
5. Le fichier écrit avant la suppression est toujours présent.

L'adresse IP peut être différente : identité DNS stable ≠ adresse IP stable.

## 3.8 Réduire le nombre de réplicas

**Objectif** — Observer l'ordre de suppression et le devenir des PVC.

**Commandes**

```bash
kubectl get pods

# Réduire à un seul Pod et observer
kubectl scale statefulset cache --replicas=1
kubectl get pods -w
kubectl get pvc

# Remonter à trois Pods et vérifier les données de cache-1
kubectl scale statefulset cache --replicas=3
kubectl wait --for=condition=Ready pod/cache-1 --timeout=120s
kubectl exec cache-1 -- cat /usr/share/nginx/html/index.html
```

**Résultat attendu**

- Les Pods sont supprimés dans l'ordre inverse : `cache-2`, puis `cache-1` ; `cache-0` est conservé.
- `data-cache-1` et `data-cache-2` restent présents et sont réutilisés à la remontée.
- `cache-1` affiche toujours `Je suis cache-1`.

<<<<<<< HEAD
**À retenir** — Réduire les réplicas ne supprime pas les PVC : les données sont protégées contre une simple réduction de capacité.
=======
### Étape 5 — Job : un traitement qui se termine
Dans Kubernetes, Job et CronJob permettent d'exécuter des tâches ponctuelles ou périodiques, contrairement aux Deployments qui maintiennent des applications en fonctionnement permanent.

Un Job permet d'exécuter un ou plusieurs Pods jusqu'à ce qu'une tâche soit terminée avec succès.
>>>>>>> 6ac40d7f0390104f616116edb62205e730b0fb5f

> Supprimer un StatefulSet ne supprime pas ses PVC par défaut. Supprimer un namespace supprime les objets qu'il contient, dont les PVC. Le devenir des PV et des données dépend de la politique de récupération (`reclaimPolicy`) du stockage.

# 4. Job : exécuter un traitement jusqu'à sa réussite

## 4.1 Pourquoi un Job ?

Un Deployment maintient des Pods en fonctionnement. Un Job exécute un traitement qui doit **se terminer** : import d'un fichier CSV, migration de schéma, génération de rapport, calcul de statistiques, traitement d'un lot de fichiers.

Lorsqu'un Pod du Job se termine avec succès, le Job enregistre cette réussite et vérifie si le nombre demandé est atteint.

![Un Job qui attend trois réussites, deux à la fois ; un CronJob qui crée un Job chaque minute](img/lab14-fig2.svg)

## 4.2 Paramètres essentiels

| Paramètre | Signification |
|---|---|
| `completions` | Nombre de Pods qui doivent terminer avec succès |
| `parallelism` | Nombre maximal de Pods du Job exécutés simultanément |
| `backoffLimit` | Nombre de tentatives en échec tolérées avant que le Job soit en échec |
| `activeDeadlineSeconds` | Durée maximale autorisée pour l'exécution du Job |
| `ttlSecondsAfterFinished` | Délai avant le nettoyage automatique d'un Job terminé |
| `restartPolicy` | Politique de redémarrage des conteneurs du Pod |

- Avec `completions: 3` et `parallelism: 2` : trois réussites au total, au maximum deux Pods actifs en même temps. Le contrôleur crée les Pods selon les besoins, les ressources disponibles et les résultats.
- `restartPolicy` doit valoir `Never` ou `OnFailure` :
  - `Never` : le conteneur en échec ne redémarre pas ; le Job peut créer un autre Pod ;
  - `OnFailure` : le kubelet peut redémarrer le conteneur dans le même Pod.

## 4.3 Créer le Job `calcul-pi`

**Objectif** — Obtenir trois exécutions réussies, deux au maximum en parallèle.

### Fichier [`job.yaml`](manifestes/job.yaml)

```yaml
apiVersion: batch/v1            # groupe d'API des Jobs et CronJobs
kind: Job
metadata:
  name: calcul-pi
spec:
  completions: 3                # trois exécutions réussies attendues
  parallelism: 2                # deux Pods au maximum simultanément
  backoffLimit: 2               # deux échecs tolérés (pas deux réussites attendues)
  ttlSecondsAfterFinished: 600  # Job terminé et dépendances supprimés après 10 minutes
  template:                     # modèle du Pod créé par le Job
    spec:
      # Never : pas de redémarrage du conteneur dans ce Pod ; choisi pour
      # observer facilement les Pods qui réussissent et ceux qui échouent.
      restartPolicy: Never
      containers:
        - name: pi
          image: busybox:1.36
          command:              # remplace la commande par défaut de l'image
            - sh
            - -c                # interprète la chaîne suivante comme un script
            - |
              echo "Pod $HOSTNAME : calcul en cours"
              sleep 5
              echo "pi = 3.14159"
          # $HOSTNAME contient le nom du Pod ; sleep 5 simule le traitement.
          # Pi n'est pas réellement calculé : le résultat affiché est fictif.
```

**Commandes**

```bash
kubectl apply -f job.yaml

# Suivre le Job jusqu'aux trois réussites (Ctrl+C pour arrêter)
kubectl get job calcul-pi -w

# Pods créés par ce Job (label job-name)
kubectl get pods -l job-name=calcul-pi

# Journaux de tous les Pods, préfixés par le nom du Pod
kubectl logs -l job-name=calcul-pi --prefix
```

**Résultat attendu** (noms et ordre variables)

```text
calcul-pi-xxxxx: Pod calcul-pi-xxxxx : calcul en cours
calcul-pi-xxxxx: pi = 3.14159
calcul-pi-yyyyy: Pod calcul-pi-yyyyy : calcul en cours
calcul-pi-yyyyy: pi = 3.14159
calcul-pi-zzzzz: Pod calcul-pi-zzzzz : calcul en cours
calcul-pi-zzzzz: pi = 3.14159
```

**À retenir** — Le label `job-name=<nom>` sélectionne les Pods d'un Job.

## 4.4 Observer un Job qui échoue

**Objectif** — Voir les tentatives et l'échec définitif d'un Job.

**Commandes**

```bash
# exit 1 : code de retour non nul, l'exécution est considérée en échec
kubectl create job echec --image=busybox:1.36 -- sh -c 'echo "Erreur volontaire"; exit 1'

# Observer le Job et ses Pods
kubectl get jobs
kubectl get pods -l job-name=echec

# Détails, événements et journaux
kubectl describe job echec
kubectl logs -l job-name=echec --prefix
```

**Résultat attendu** — Le Job effectue des tentatives supplémentaires, puis, une fois la limite dépassée, se termine avec la condition `Failed` et la raison `BackoffLimitExceeded`.

**À retenir** — Les tentatives ne sont pas immédiates : le contrôleur Job applique une temporisation progressive après chaque échec.

# 5. CronJob : programmer l'exécution de Jobs

## 5.1 Pourquoi un CronJob ?

Un CronJob crée des Jobs selon un calendrier : sauvegarde nocturne, rapport matinal, nettoyage hebdomadaire, synchronisation horaire.

```text
CronJob --(crée selon le calendrier)--> Job --(crée et supervise)--> Pod --(exécute)--> Commande
```

Un CronJob ne lance pas directement de conteneur : il crée un Job, qui crée un ou plusieurs Pods.

## 5.2 Syntaxe Cron

```text
┌──────── minute (0 à 59)
│ ┌────── heure (0 à 23)
│ │ ┌──── jour du mois (1 à 31)
│ │ │ ┌── mois (1 à 12)
│ │ │ │ ┌ jour de la semaine (0 à 6)
│ │ │ │ │
* * * * *
```

| Expression | Signification |
|---|---|
| `*/5 * * * *` | Toutes les cinq minutes |
| `0 * * * *` | Au début de chaque heure |
| `0 2 * * *` | Tous les jours à 02 h 00 |
| `30 7 * * 1-5` | Du lundi au vendredi à 07 h 30 |
| `0 0 1 * *` | Le premier jour de chaque mois à minuit |

Symboles : `*` toutes les valeurs · `*/n` toutes les `n` unités · `a-b` intervalle · `a,b` valeurs précises.

## 5.3 Créer et observer le CronJob `sauvegarde`

**Objectif** — Créer un Job de sauvegarde chaque minute.

### Fichier [`cronjob.yaml`](manifestes/cronjob.yaml)

```yaml
apiVersion: batch/v1
kind: CronJob                       # planificateur de Jobs
metadata:
  name: sauvegarde
spec:
  schedule: "*/1 * * * *"           # toutes les minutes
  timeZone: Africa/Tunis            # fuseau de schedule (Kubernetes 1.27 et plus)
  concurrencyPolicy: Forbid         # pas de nouveau Job si le précédent est encore actif
  successfulJobsHistoryLimit: 3     # trois derniers Jobs réussis conservés
  failedJobsHistoryLimit: 1         # dernier Job en échec conservé
  jobTemplate:                      # modèle du Job créé à chaque échéance
    spec:
      template:                     # modèle du Pod créé par le Job
        spec:
          # OnFailure : le kubelet peut redémarrer le conteneur dans le même Pod.
          # (Never dans le Job précédent : le Pod en échec reste terminé et le Job
          # en crée un nouveau. Le choix dépend de la reprise et du diagnostic voulus.)
          restartPolicy: OnFailure
          containers:
            - name: sauvegarde
              image: busybox:1.36
              command:
                - sh
                - -c
                - |
                  echo "Sauvegarde du $(date '+%F %T')"
              # $(date '+%F %T') insère la date : année-mois-jour heure:minute:seconde
```

**Politiques de concurrence**

| Valeur | Comportement |
|---|---|
| `Allow` | Plusieurs Jobs du même CronJob en même temps. Valeur par défaut. |
| `Forbid` | Pas de nouvelle exécution si la précédente est active ; l'échéance peut être ignorée. |
| `Replace` | Arrête le Job précédent et le remplace par le nouveau. |

Ces politiques ne concernent que les Jobs d'un même CronJob : elles ne remplacent pas le verrouillage contre les doubles traitements dans l'application.

**Commandes**

```bash
kubectl apply -f cronjob.yaml

# Le CronJob, les Jobs créés et leurs Pods
kubectl get cronjob
kubectl get jobs
kubectl get pods

# Attendre un peu plus de deux minutes, puis réexaminer
sleep 130
kubectl get cronjob,jobs

# Journaux d'un Job (remplacer NOM_DU_JOB par un nom affiché par kubectl get jobs)
kubectl logs job/NOM_DU_JOB
```

**Résultat attendu** — Un nouveau Job apparaît chaque minute ; ses journaux affichent `Sauvegarde du <date heure>`.

## 5.4 Déclencher, suspendre et reprendre

**Objectif** — Tester le traitement sans attendre le calendrier, puis contrôler la planification.

**Commandes**

```bash
# Créer immédiatement un Job à partir du modèle du CronJob
kubectl create job sauvegarde-manuelle --from=cronjob/sauvegarde
kubectl get jobs
kubectl get pods

# Suspendre les nouvelles créations de Jobs
kubectl patch cronjob sauvegarde -p '{"spec":{"suspend":true}}'
kubectl get cronjob sauvegarde

# Reprendre la planification
kubectl patch cronjob sauvegarde -p '{"spec":{"suspend":false}}'
```

**Résultat attendu** — Le Job `sauvegarde-manuelle` s'exécute aussitôt ; `kubectl get cronjob` affiche `SUSPEND True`, puis `False`.

**À retenir** — La suspension empêche les nouvelles exécutions planifiées, mais n'arrête pas les Jobs déjà lancés.

## 5.5 Points de vigilance

- Un CronJob n'est pas une horloge temps réel : la création d'un Job peut être légèrement décalée.
- Une échéance peut être ignorée, notamment avec `concurrencyPolicy: Forbid` si l'exécution précédente est toujours active.
- Un traitement doit idéalement tolérer une exécution répétée (idempotence).
- Le fuseau horaire doit être explicite si le calendrier dépend de l'heure locale.
- Les limites d'historique contrôlent les anciens Jobs conservés, pas la durée de conservation des sauvegardes produites.
- Un CronJob ne garantit pas qu'une sauvegarde est correcte : le script doit vérifier le résultat et signaler les erreurs.

# 6. Exercice d'application

Réaliser les tâches suivantes sans recopier directement les manifestes précédents.

## Exercice 1 — StatefulSet

1. Créer un namespace `entrainement`.
2. Créer un Service Headless nommé `web-stateful`.
3. Créer un StatefulSet nommé `web-stateful` avec trois Pods Nginx.
4. Configurer un PVC de 200 Mi par Pod.
5. Vérifier les noms des Pods et les PVC créés.
6. Écrire un fichier différent dans chaque volume.
7. Supprimer `web-stateful-1` et vérifier que son fichier est toujours présent après recréation.
8. Réduire le StatefulSet à un Pod, puis le remonter à trois Pods.
9. Vérifier le devenir des PVC.

## Exercice 2 — Job

Créer un Job `rapport` qui :

- doit obtenir quatre exécutions réussies ;
- exécute au maximum deux Pods en parallèle ;
- affiche le nom du Pod ;
- attend trois secondes ;
- affiche `Rapport généré` ;
- utilise `restartPolicy: Never`.

Questions :

1. Combien de réussites sont attendues ?
2. Combien de Pods peuvent être actifs simultanément ?
3. Que se passe-t-il si une exécution retourne le code `1` ?
4. Quelle commande permet d'afficher les journaux de tous les Pods du Job ?

## Exercice 3 — CronJob

Créer un CronJob `rapport-quotidien` qui s'exécute du lundi au vendredi à 07 h 30 (heure de Tunis) et affiche :

- la date ;
- le nom du Pod ;
- le nombre de fichiers et de répertoires présents dans `/etc`.

Aides :

- Expression cron : `30 7 * * 1-5`
- Commande de comptage : `ls -1 /etc | wc -l`
- Fuseau horaire : `Africa/Tunis`

Questions :

1. Quel est le rôle de `schedule` ?
2. Quelle est la différence entre `jobTemplate` et `template` ?
3. Comment suspendre le CronJob sans le supprimer ?
4. Comment déclencher un Job immédiatement à partir du CronJob ?

# 7. Nettoyage

**Objectif** — Supprimer les ressources du laboratoire et revenir au namespace `default`.

**Commandes**

```bash
# Supprime les ressources namespacées : StatefulSets, Jobs, CronJobs, Pods, PVC
kubectl delete namespace lab14

# Revenir au namespace default et vérifier
kubectl config set-context --current --namespace=default
kubectl config view --minify
```

**À retenir** — Le devenir des volumes physiques dépend de la politique de récupération des PV (`persistentVolumeReclaimPolicy`) et du provisionneur. La vérifier avant de supprimer des données importantes.

# 8. Synthèse

| Objet ou notion | Rôle essentiel |
|---|---|
| StatefulSet | Gérer des Pods avec une identité stable et un ordre contrôlé |
| Service Headless | Permettre la résolution DNS individuelle des Pods |
| PVC | Demander un volume persistant |
| PV | Représenter le volume de stockage fourni |
| StorageClass | Décrire le provisionnement du stockage |
| `volumeClaimTemplates` | Créer un PVC individuel pour chaque Pod StatefulSet |
| Job | Exécuter un traitement jusqu'au nombre de réussites demandé |
| `completions` | Définir le nombre de réussites attendues |
| `parallelism` | Définir le nombre maximal d'exécutions simultanées |
| `backoffLimit` | Définir la limite de tentatives en échec |
| CronJob | Créer des Jobs selon un calendrier |
| `schedule` | Définir le calendrier au format cron |
| `concurrencyPolicy` | Définir le comportement en cas de chevauchement des exécutions |

## Les trois idées à retenir

1. **StatefulSet** : les Pods ont une identité stable et peuvent retrouver leur propre volume persistant.
2. **Job** : Kubernetes exécute un traitement jusqu'à obtenir le nombre de réussites demandé, ou jusqu'à ce que le Job échoue.
3. **CronJob** : Kubernetes crée des Jobs selon un calendrier ; chaque Job crée ensuite ses Pods.
