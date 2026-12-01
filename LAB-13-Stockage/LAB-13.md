<h1 align="center">LAB 13 — Persister les données : volumes, PV, PVC et StorageClass</h1>

<p align="center"><em>Une base de données ne peut pas oublier. Où écrire des données pour qu'elles survivent au Pod qui les a produites ?</em></p>

## Objectifs

À la fin de ce lab, vous saurez :

- distinguer stockage éphémère et stockage persistant ;
- créer un PersistentVolume et le réclamer avec un PersistentVolumeClaim ;
- expliquer les modes d'accès et la politique de récupération ;
- provisionner dynamiquement un volume avec une StorageClass ;
- déployer MySQL et phpMyAdmin avec des données qui survivent aux Pods.

---

## 1. Mise en situation

Au LAB 12, les notes de knote disparaissaient avec le Pod MongoDB. L'équipe base de données exige des données **persistantes**, et l'équipe applicative une interface **phpMyAdmin** pour les consulter.

---

## 2. Notions théoriques

### 2.1 Stockage éphémère et stockage persistant

Le système de fichiers d'un conteneur **disparaît avec lui**, et un volume `emptyDir` disparaît avec le Pod. Pour des données qui doivent survivre (bases de données, fichiers déposés par les utilisateurs), Kubernetes sépare la **demande** de stockage de sa **fourniture** :

![Le Pod demande, le PVC réserve, le PV fournit ; la StorageClass automatise](img/lab13-fig1.svg)

| Objet | Qui le crée ? | Portée |
|---|---|---|
| PersistentVolume (PV) | L'administrateur, ou une StorageClass | Cluster |
| PersistentVolumeClaim (PVC) | Le développeur | Namespace |
| StorageClass | L'administrateur | Cluster |

Cette séparation rend les manifestes **portables** : le même PVC « 2 Gi en RWO » obtient un disque EBS sur AWS, un disque managé sur Azure ou un dossier local sur Minikube, selon la StorageClass du cluster.

### 2.2 Le provisionnement dynamique

Créer un PV à la main pour chaque demande ne tient pas à l'échelle. Une **StorageClass** décrit un type de stockage (rapide, répliqué, économique) et le **provisionneur** associé, qui crée un PV **au moment où un PVC le demande**. Une classe peut être marquée **par défaut** : elle sert à tout PVC qui n'en précise pas.

| Champ de la StorageClass | Rôle |
|---|---|
| `provisioner` | Le pilote qui crée les volumes (CSI du cloud, local-path…) |
| `reclaimPolicy` | `Delete` (défaut) ou `Retain` pour les PV créés |
| `volumeBindingMode` | `Immediate`, ou `WaitForFirstConsumer` : attendre de savoir sur quel nœud ira le Pod |
| `allowVolumeExpansion` | Autoriser l'agrandissement d'un PVC existant |

---

## 3. Énoncé

Dans un namespace dédié `lab13` :

1. Créez un PersistentVolume statique sur `minikube-m03` et réclamez-le avec un PersistentVolumeClaim.
2. Écrivez une donnée sur ce volume avec un premier Pod, puis relisez-la avec un second.
3. Supprimez le PVC et observez l'effet de la politique de récupération `Retain`.
4. Installez la StorageClass `local-path` et faites-en la classe par défaut.
5. Déployez MySQL et phpMyAdmin avec un volume provisionné dynamiquement, puis vérifiez que les données survivent à la destruction du Pod MySQL.

---

## 4. Réalisation pas à pas

### Étape 1 — Préparer l'espace de travail

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl create namespace lab13
kubectl config set-context --current --namespace=lab13
mkdir -p ~/lab13 && cd ~/lab13
```

### Étape 2 — PV statique

Créez un PV de type `hostPath` attaché au disque de `minikube-m03` (adapté au labo ; en production : NFS, Ceph, disque cloud…).

$\color{#8250df}{\textsf{Fichier}}$ [`pv-statique.yaml`](manifestes/pv-statique.yaml)

```yaml

# PersistentVolume
apiVersion: v1
kind: PersistentVolume

metadata:
  name: pv-donnees

spec:
  # 1. Capacité et modes d'accès
  capacity:
    storage: 1Gi

  accessModes:
    - ReadWriteOnce             # Montage en lecture/écriture par un seul nœud à la fois

  # 2. Politique de conservation des données
  persistentVolumeReclaimPolicy: Retain
  # Retain : le PV et les données sont conservés après suppression du PVC

  # 3. Classe de stockage
  storageClassName: manuel
  # Le PVC devra demander la même classe pour pouvoir se lier à ce PV

  # 4. Emplacement physique du stockage
  hostPath:
    path: /srv/pv-donnees
    type: DirectoryOrCreate    # Crée le répertoire s'il n'existe pas

  # 5. Localisation du volume sur un nœud précis
  nodeAffinity:
    required:
      nodeSelectorTerms:
        - matchExpressions:
            - key: kubernetes.io/hostname
              operator: In
              values:
                - minikube-m03


---

# PersistentVolumeClaim
apiVersion: v1
kind: PersistentVolumeClaim

metadata:
  name: donnees

spec:
  # 1. Classe de stockage recherchée
  storageClassName: manuel

  # 2. Mode d'accès demandé
  accessModes:
    - ReadWriteOnce

  # 3. Capacité minimale souhaitée
  resources:
    requests:
      storage: 500Mi
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f pv-statique.yaml
kubectl get pv,pvc
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME                          CAPACITY   ACCESS MODES   RECLAIM POLICY   STATUS   CLAIM STORAGECLASS
persistentvolume/pv-donnees   1Gi        RWO            Retain           Bound    lab13/donnees manuel
NAME                            STATUS   VOLUME       CAPACITY   ACCESS MODES   STORAGECLASS
persistentvolumeclaim/donnees   Bound    pv-donnees   1Gi        RWO            manuel
```

Le PVC demandait 500 Mi : il obtient le PV entier (1 Gi). Écrivez une donnée avec un premier Pod, supprimez-le, puis relisez-la avec un second :

$\color{#8250df}{\textsf{Fichier}}$ [`pod-volume.yaml`](manifestes/pod-volume.yaml)

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: ecrivain
spec:
  restartPolicy: Never
  containers:
    - name: c
      image: busybox:1.36
      command: ["sh", "-c", "date > /d/preuve.txt; cat /d/preuve.txt"]
      volumeMounts:
        - name: d
          mountPath: /d
  volumes:
    - name: d
      persistentVolumeClaim:         # volume fourni par un PVC
        claimName: donnees           # le Pod ne connaît que le PVC
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f pod-volume.yaml
sleep 10; kubectl logs ecrivain
kubectl delete pod ecrivain
sed 's/ecrivain/lecteur/; s/date > \/d\/preuve.txt; //' pod-volume.yaml | kubectl apply -f -
sleep 10; kubectl logs lecteur; kubectl get pod lecteur -o wide
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
Thu Nov 27 09:41:12 UTC 2026
Thu Nov 27 09:41:12 UTC 2026
NAME      READY   STATUS      RESTARTS   AGE   IP              NODE
lecteur   0/1     Completed   0          6s    10.244.126.20   minikube-m03
```

La donnée a survécu au Pod, et le scheduler a placé `lecteur` sur `minikube-m03`, là où est le volume.

### Étape 3 — Politique de récupération

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl delete pod lecteur
kubectl delete pvc donnees
kubectl get pv pv-donnees
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME         CAPACITY   ACCESS MODES   RECLAIM POLICY   STATUS     CLAIM           STORAGECLASS
pv-donnees   1Gi        RWO            Retain           Released   lab13/donnees   manuel
```

Avec `Retain`, le PV passe `Released` : les données restent sur le disque, mais le PV n'est **pas réattribué** automatiquement. Un administrateur doit les sauvegarder ou les effacer, puis supprimer le PV. Avec `Delete`, le disque est détruit avec le PVC.

| Mode d'accès | Abrégé | Signification |
|---|---|---|
| ReadWriteOnce | RWO | Lecture-écriture par un nœud |
| ReadWriteOncePod | RWOP | Lecture-écriture par un seul Pod |
| ReadOnlyMany | ROX | Lecture par plusieurs nœuds |
| ReadWriteMany | RWX | Lecture-écriture par plusieurs nœuds (NFS, CephFS…) |

### Étape 4 — Provisionnement dynamique
Tu souhaites créer un Pod qui utilise un volume persistant pour stocker les données d'une application.
Par exemple, une base de données MySQL.
Le Pod est placé sur k8s-worker1.

La question : où Kubernetes doit-il créer le volume physique ?

Il doit être créé sur le nœud qui héberge le Pod, donc k8s-worker1, si on utilise un stockage local propre à chaque nœud.
####  Comprendre le problème avec la classe standard
Minikube fournit une StorageClass appelée standard.

Une StorageClass indique à Kubernetes comment créer automatiquement des volumes persistants.

Créer le volume dès la création du PVC, sans attendre de connaître le nœud sur lequel le Pod sera planifié.

Prenons cet exemple :
1. Tu crées un PVC (demande de stockage).
2. Kubernetes crée immédiatement un PV.
3. Le volume est créé sur un nœud.
4. Ensuite, Kubernetes place le Pod sur un autre nœud.
   
ce qui pose problème avec plusieurs nœuds. Activez l'addon `local-path`, qui crée chaque volume **sur le nœud du Pod**, et faites-en la classe par défaut :

$\color{#0969da}{\textsf{Commandes}}$

```bash
# ============================================================
# 1. Activer le provisionneur de stockage Rancher
# ============================================================

# Active l'addon Storage Provisioner Rancher dans Minikube
# Il permet de créer automatiquement des volumes locaux
# lorsqu'un PVC demande du stockage

minikube addons enable storage-provisioner-rancher


# ============================================================
# 2. Vérifier le déploiement du provisionneur
# ============================================================

# Attendre que le Deployment local-path-provisioner
# soit opérationnel dans le namespace local-path-storage

kubectl -n local-path-storage rollout status deployment/local-path-provisioner


# ============================================================
# 3. Désactiver la StorageClass par défaut actuelle
# ============================================================

# Retirer le statut de classe de stockage par défaut
# à la StorageClass "standard"

kubectl annotate storageclass standard \
  storageclass.kubernetes.io/is-default-class=false --overwrite


# ============================================================
# 4. Définir local-path comme StorageClass par défaut
# ============================================================

# Désigner "local-path" comme classe de stockage par défaut
# Les PVC sans storageClassName utiliseront cette classe

kubectl annotate storageclass local-path \
  storageclass.kubernetes.io/is-default-class=true --overwrite


# ============================================================
# 5. Vérifier les StorageClasses disponibles
# ============================================================

# Afficher les classes de stockage et identifier celle
# qui est définie par défaut (DEFAULT)

kubectl get storageclass
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME                   PROVISIONER             RECLAIMPOLICY   VOLUMEBINDINGMODE      AGE
local-path (default)   rancher.io/local-path        Delete          WaitForFirstConsumer   20s
standard               k8s.io/minikube-hostpath     Delete          Immediate              2d
```

Un PVC sans `storageClassName` utilise désormais `local-path`. Le PV est créé **automatiquement**, au moment où un Pod utilise le PVC (`WaitForFirstConsumer`) : le volume est ainsi créé sur le nœud où le Pod a été placé.

### Étape 5 — MySQL et phpMyAdmin persistants

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl create secret generic mysql-secrets --from-literal=root-password='Lab13-Root!'
```

$\color{#8250df}{\textsf{Fichier}}$ [`mysql.yaml`](manifestes/mysql.yaml)

```yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: mysql-data
spec:
  accessModes: [ReadWriteOnce]
  resources:
    requests:
      storage: 2Gi                   # pas de storageClassName : classe par défaut, PV créé dynamiquement
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: mysql
spec:
  replicas: 1
  strategy:
    type: Recreate                   # supprime l'ancien Pod avant le nouveau : jamais deux MySQL sur le même volume
  selector:
    matchLabels: { app: mysql }
  template:
    metadata:
      labels: { app: mysql }
    spec:
      containers:
        - name: mysql
          image: mysql:8.4
          ports:
            - containerPort: 3306
          env:
            - name: MYSQL_ROOT_PASSWORD
              valueFrom:
                secretKeyRef: { name: mysql-secrets, key: root-password }
          volumeMounts:
            - name: data
              mountPath: /var/lib/mysql
      volumes:
        - name: data
          persistentVolumeClaim:
            claimName: mysql-data
---
apiVersion: v1
kind: Service
metadata:
  name: mysql-service
spec:
  selector: { app: mysql }
  ports:
    - port: 3306
      targetPort: 3306
```

$\color{#8250df}{\textsf{Fichier}}$ [`phpmyadmin.yaml`](manifestes/phpmyadmin.yaml)

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: phpmyadmin
spec:
  replicas: 1
  selector:
    matchLabels: { app: phpmyadmin }
  template:
    metadata:
      labels: { app: phpmyadmin }
    spec:
      containers:
        - name: phpmyadmin
          image: phpmyadmin:5.2
          ports:
            - containerPort: 80
          env:
            - name: PMA_HOST
              value: mysql-service      # nom du Service MySQL
            - name: PMA_PORT
              value: "3306"
---
apiVersion: v1
kind: Service
metadata:
  name: phpmyadmin-service
spec:
  type: NodePort
  selector: { app: phpmyadmin }
  ports:
    - port: 80
      targetPort: 80
      nodePort: 31080
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f mysql.yaml -f phpmyadmin.yaml
kubectl get pvc,pv
kubectl rollout status deployment/mysql --timeout=180s
```

Publiez phpMyAdmin vers Windows (`kubectl port-forward --address 0.0.0.0 svc/phpmyadmin-service 8080:80 &`), ouvrez `http://192.168.56.10:8080`, connectez-vous en `root` avec le mot de passe du Secret, créez une base `inventaire` et une table. Puis détruisez le Pod MySQL :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl delete pod -l app=mysql
kubectl rollout status deployment/mysql
kubectl exec deploy/mysql -- sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD" -e "SHOW DATABASES;"' | grep inventaire
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
inventaire
```

> **Attention** — `local-path` stocke les données sur le disque d'**un** nœud. Si ce nœud tombe, la base est indisponible. En production, on utilise un stockage répliqué (Ceph/Rook, Longhorn, disque cloud) ou une réplication applicative.

---

## 5. Exercice

1. Passez `mysql` à 2 réplicas. Que se passe-t-il ? Pourquoi ce n'est pas la bonne façon de répliquer une base ?
2. Supprimez le PVC `mysql-data` alors que MySQL tourne. Que constatez-vous (`kubectl get pvc`) ? Quel mécanisme protège le volume ?


---

## 6. Nettoyage

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl delete namespace lab13
kubectl delete pv pv-donnees
kubectl config set-context --current --namespace=default
```

Conservez `local-path` : il servira aux LAB 14 et 18.

---

## À retenir

| Notion | En une phrase |
|---|---|
| PVC | Une demande de stockage, dans un namespace |
| PV | Un volume réel, à l'échelle du cluster |
| StorageClass | Crée les PV à la demande |
| `Retain` / `Delete` | Garder ou détruire les données quand le PVC disparaît |
