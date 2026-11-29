<h1 align="center">LAB 09 — Configurer les applications : ConfigMaps et Secrets</h1>

<p align="center"><em>Une même image doit tourner partout, du poste du développeur à la production. Tout ce qui change d'un environnement à l'autre sort de l'image.</em></p>

## Objectifs

À la fin de ce lab, vous saurez :

- créer une ConfigMap à partir de valeurs littérales, d'un fichier ou d'un manifeste ;
- l'injecter dans un conteneur en variables d'environnement ou en fichiers ;
- configurer un reverse proxy nginx par un fichier monté depuis une ConfigMap ;
- stocker un mot de passe dans un Secret et l'utiliser dans MySQL ;
- expliquer pourquoi un Secret n'est pas chiffré par défaut.

---

## 1. Mise en situation

L'équipe développement livre des images génériques. À vous de leur fournir, selon l'environnement, l'adresse de la base de données, la configuration du proxy et les mots de passe, **sans reconstruire les images**.

---

## 2. Notions théoriques

### 2.1 Séparer la configuration de l'image

Une bonne image de conteneur est **la même** en développement, en recette et en production. Ce qui change d'un environnement à l'autre (adresse de la base, niveau de journalisation, mots de passe) doit donc venir **de l'extérieur** de l'image. Kubernetes fournit deux objets pour cela : la **ConfigMap** pour la configuration ordinaire, le **Secret** pour les données sensibles.

![Deux façons d'injecter une ConfigMap ou un Secret dans un conteneur](img/lab09-fig1.svg)

| Injection | Lecture par l'application | Mise à jour |
|---|---|---|
| Variables (`env`, `envFrom`) | `$LOG_LEVEL` | Au redémarrage du conteneur seulement |
| Fichiers (volume) | Un fichier par clé | Automatique (environ 1 min), sauf montage `subPath` |

### 2.2 Un fichier de configuration complet dans une ConfigMap

Une clé de ConfigMap peut contenir un **fichier entier** : un `nginx.conf`, un `application.properties`, un script. Monté en volume, chaque clé devient un fichier dont le **nom est la clé**. C'est la manière standard de fournir sa configuration à un logiciel existant, sans reconstruire son image.

### 2.3 Le Secret, et ses limites

Un **Secret** se manipule comme une ConfigMap, mais Kubernetes le traite à part : il n'apparaît pas dans `kubectl describe`, il n'est écrit que dans la mémoire des nœuds (tmpfs) quand il est monté, et le RBAC peut en restreindre la lecture.

![Encodé n'est pas chiffré : où se trouve la vraie protection d'un Secret](img/lab09-fig3.svg)

En production, on complète avec le **chiffrement d'etcd au repos** et souvent un coffre externe (Vault, AWS Secrets Manager, Azure Key Vault) synchronisé par External Secrets Operator.

---

## 3. Énoncé

Dans un namespace dédié `lab09` :

1. Créez une ConfigMap `app-config` et injectez-la dans un Pod sous forme de variables d'environnement, puis constatez qu'une modification n'est pas prise en compte à chaud.
2. Déployez l'application `whoami` et un reverse proxy nginx dont le fichier de configuration provient d'une ConfigMap montée en volume.
3. Stockez les mots de passe de MySQL dans un Secret, vérifiez qu'il est seulement encodé, puis utilisez-le dans un Pod MySQL.

---

## 4. Réalisation pas à pas

### Étape 1 — Préparer l'espace de travail

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl create namespace lab09
kubectl config set-context --current --namespace=lab09
mkdir -p ~/lab09 && cd ~/lab09
```
### Étape 2 --- Utiliser une ConfigMap avec des variables d'environnement

### 1.1. Objectif

Nous allons créer une petite application qui affiche deux messages.

Les messages seront stockés dans une ConfigMap et transmis au conteneur
sous forme de variables d'environnement.

Résultat attendu :

``` text
Bonjour les étudiants !
Bienvenue dans le cours Kubernetes.
```

## 1.2. Créer la ConfigMap

Créer le fichier `message.yaml` :

``` yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: app-config
data:
  MESSAGE: "Bonjour les étudiants !"
  COURS: "Bienvenue dans le cours Kubernetes."
```

Appliquer le manifeste :

``` bash
kubectl apply -f message.yaml
```

Vérifier la création :

``` bash
kubectl get configmap
kubectl describe configmap app-config
```

Afficher le contenu de la ConfigMap :

``` bash
kubectl get configmap app-config -o yaml
```

### Comprendre le manifeste

-   `kind: ConfigMap` : crée une ressource de type ConfigMap.
-   `metadata.name` : définit le nom de la ConfigMap.
-   `data` : contient les paramètres sous forme de paires clé/valeur.
-   `MESSAGE` et `COURS` : sont les noms des deux paramètres.

La ConfigMap contient donc :

  Clé         Valeur
  ----------- ---------------------------------------
  `MESSAGE`   `Bonjour les étudiants !`
  `COURS`     `Bienvenue dans le cours Kubernetes.`

## 1.3. Créer un Pod qui utilise la ConfigMap

Créer le fichier `pod.yaml` :

``` yaml
apiVersion: v1
kind: Pod
metadata:
  name: test-config
spec:
  containers:
    - name: app
      image: busybox:1.36
      command: ["/bin/sh", "-c"]
      args:
        - echo "$MESSAGE";
          echo "$COURS";
          sleep 3600
      envFrom:
        - configMapRef:
            name: app-config
```

Appliquer le manifeste :

``` bash
kubectl apply -f pod.yaml
```

Vérifier l'état du Pod :

``` bash
kubectl get pod test-config
```

Attendre que le Pod soit à l'état `Running` :

``` bash
kubectl wait --for=condition=Ready pod/test-config --timeout=120s
```

### Comprendre le point essentiel : `envFrom`

``` yaml
envFrom:
  - configMapRef:
      name: app-config
```

Cette instruction demande à Kubernetes de récupérer toutes les clés de
la ConfigMap `app-config` et de les créer comme variables
d'environnement dans le conteneur.

Le conteneur dispose donc de ces variables :

``` text
MESSAGE="Bonjour les étudiants !"
COURS="Bienvenue dans le cours Kubernetes."
```

La commande du conteneur affiche ces deux variables, puis `sleep 3600`
maintient le conteneur en fonctionnement afin de pouvoir l'inspecter.

## 1.4. Vérifier le résultat

Afficher les logs :

``` bash
kubectl logs test-config
```

Résultat attendu :

``` text
Bonjour les étudiants !
Bienvenue dans le cours Kubernetes.
```

Afficher séparément les variables d'environnement :

``` bash
kubectl exec test-config -- printenv MESSAGE
kubectl exec test-config -- printenv COURS
```

## 1.5. Modifier la ConfigMap

Modifier le fichier `message.yaml` :

``` yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: app-config
data:
  MESSAGE: "Bienvenue dans notre laboratoire !"
  COURS: "Formation Kubernetes."
```

Appliquer la modification :

``` bash
kubectl apply -f message.yaml
```

**Attention :** les variables d'environnement d'un conteneur déjà
démarré ne sont pas actualisées automatiquement lorsque la ConfigMap
change.

Il faut recréer le Pod pour qu'il récupère les nouvelles valeurs :

``` bash
kubectl delete pod test-config
kubectl apply -f pod.yaml
```

Attendre le démarrage et vérifier :

``` bash
kubectl wait --for=condition=Ready pod/test-config --timeout=120s
kubectl logs test-config
```

Résultat attendu :

``` text
Bienvenue dans notre laboratoire !
Formation Kubernetes.
```

## 1.6. À retenir

-   Une ConfigMap permet de séparer la configuration de l'image de
    l'application.
-   `envFrom.configMapRef` injecte les clés de la ConfigMap sous forme
    de variables d'environnement.
-   Une modification de la ConfigMap ne modifie pas les variables
    d'environnement d'un conteneur déjà démarré.
-   Il faut redémarrer ou recréer le Pod pour récupérer les nouvelles
    variables.

------------------------------------------------------------------------

### Étape 2 (exemple 2) — Variables d'environnement depuis une ConfigMap

$\color{#8250df}{\textsf{Fichier}}$ [`cm-app.yaml`](manifestes/cm-app.yaml)

```yaml
apiVersion: v1
kind: ConfigMap                    # configuration non sensible, séparée de l'image
metadata:
  name: app-config
data:                              # paires clé/valeur (toujours des chaînes)
  DATABASE: mongodb
  DATABASE_URI: mongodb://mongo:27017/dev
  LOG_LEVEL: info
```

$\color{#8250df}{\textsf{Fichier}}$ [`pod-env.yaml`](manifestes/pod-env.yaml)

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: pod-env
spec:
  restartPolicy: Never                  # ne pas redémarrer le conteneur (défaut : Always)
  containers:
    - name: app
      image: busybox:1.36
      command: ["sh", "-c", "env | grep -E 'DATABASE|LOG|NIVEAU' | sort; sleep 3600"]
      envFrom:                          # toutes les clés deviennent des variables
        - configMapRef:                 # ConfigMap source
            name: app-config
      env:
        - name: NIVEAU_LOG              # une seule clé, sous un autre nom
          valueFrom:
            configMapKeyRef:            # lire une seule clé d'une ConfigMap
              name: app-config
              key: LOG_LEVEL            # clé lue
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f cm-app.yaml -f pod-env.yaml
kubectl logs pod-env
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
DATABASE=mongodb
DATABASE_URI=mongodb://mongo:27017/dev
LOG_LEVEL=info
NIVEAU_LOG=info
```

Modifiez la ConfigMap, puis relisez les variables :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl patch configmap app-config -p '{"data":{"LOG_LEVEL":"debug"}}'
kubectl exec pod-env -- sh -c 'echo $LOG_LEVEL'      # toujours info
```

> **Attention** — Les variables d'environnement sont lues **au démarrage** du conteneur. Une modification de la ConfigMap n'est prise en compte qu'après un redémarrage du Pod (avec un Deployment : `kubectl rollout restart`).

### Étape 3 — Un fichier de configuration : reverse proxy nginx

Objectif : un nginx qui redirige `/whoami` vers l'application `whoami`, qui répond en donnant le nom du Pod qui a traité la requête.

![Le proxy nginx lit sa configuration dans une ConfigMap](img/lab09-fig2.svg)

#### L'application whoami

$\color{#8250df}{\textsf{Fichier}}$ [`whoami.yaml`](manifestes/whoami.yaml)

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: whoami
  labels:
    app: whoami
spec:
  containers:
    - name: whoami
      image: traefik/whoami:v1.10.1
      ports:
        - containerPort: 80
---
apiVersion: v1
kind: Service
metadata:
  name: whoami
spec:
  selector:
    app: whoami
  ports:
    - port: 80
      targetPort: 80
```

#### La configuration du proxy

$\color{#8250df}{\textsf{Fichier}}$ [`proxy.conf`](manifestes/proxy.conf)

```nginx
server {
    listen 80;
    location = /whoami {
        proxy_pass http://whoami/;      # nom du Service, résolu par le DNS du cluster
    }
    location / {
        return 200 "Proxy OK - essayez /whoami\n";
    }
}
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f whoami.yaml
kubectl create configmap proxy-config --from-file=default.conf=proxy.conf
kubectl describe configmap proxy-config | head -12
```

La clé `default.conf` deviendra le **nom du fichier** dans le conteneur.

#### Le proxy

$\color{#8250df}{\textsf{Fichier}}$ [`proxy.yaml`](manifestes/proxy.yaml)

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: proxy
  labels:
    app: proxy
spec:
  containers:
    - name: proxy
      image: nginx:1.28-alpine
      volumeMounts:
        - name: config
          mountPath: /etc/nginx/conf.d     # remplace le dossier par les clés de la ConfigMap
  volumes:
    - name: config
      configMap:                           # volume alimenté par une ConfigMap : une clé = un fichier
        name: proxy-config
---
apiVersion: v1
kind: Service
metadata:
  name: proxy
spec:
  type: NodePort                           # ouvre aussi un port sur chaque nœud
  selector:
    app: proxy
  ports:
    - port: 80
      targetPort: 80
      nodePort: 31600                      # port des nœuds (plage 30000-32767)
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f proxy.yaml
kubectl exec proxy -- cat /etc/nginx/conf.d/default.conf | head -3
curl -s http://192.168.49.2:31600/
curl -s http://192.168.49.2:31600/whoami | grep -E 'Hostname|X-Real|GET'
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
Proxy OK - essayez /whoami
Hostname: whoami
GET / HTTP/1.1
```

Depuis Windows : lancez `kubectl port-forward --address 0.0.0.0 svc/proxy 8080:80 &` dans la VM, puis ouvrez `http://192.168.56.10:8080/whoami`.

> **Info** — Un volume ConfigMap est **mis à jour automatiquement** dans le conteneur (en une minute environ), contrairement aux variables. L'application doit toutefois relire son fichier : pour nginx, `kubectl exec proxy -- nginx -s reload`.

### Étape 4 — Un mot de passe dans un Secret

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl create secret generic mysql-secrets \
  --from-literal=root-password='S3cret!Lab09' \
  --from-literal=user-password='Appli2026'
kubectl get secret mysql-secrets -o yaml | grep -A2 '^data'
kubectl get secret mysql-secrets -o jsonpath='{.data.root-password}' | base64 -d; echo
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
data:
  root-password: UzNjcmV0IUxhYjA5
  user-password: QXBwbGkyMDI2
S3cret!Lab09
```

> **Attention** — Les valeurs d'un Secret sont **encodées en base64, pas chiffrées** : quiconque peut lire le Secret lit le mot de passe. La protection repose sur le RBAC (LAB 15), le chiffrement d'etcd au repos, et sur le fait de ne **jamais** committer un Secret dans Git.

Utilisez-le dans MySQL :

$\color{#8250df}{\textsf{Fichier}}$ [`mysql.yaml`](manifestes/mysql.yaml)

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: mysql
  labels:
    app: mysql
spec:
  containers:
    - name: mysql
      image: mysql:8.4
      ports:
        - containerPort: 3306
      env:
        - name: MYSQL_ROOT_PASSWORD
          valueFrom:
            secretKeyRef:                   # lire une clé d'un Secret
              name: mysql-secrets
              key: root-password
        - name: MYSQL_DATABASE
          value: boutique                   # valeur fixe écrite dans le manifeste
        - name: MYSQL_USER
          value: appli
        - name: MYSQL_PASSWORD
          valueFrom:
            secretKeyRef:
              name: mysql-secrets
              key: user-password
      volumeMounts:
        - name: secrets
          mountPath: /etc/secrets           # chaque clé devient un fichier
          readOnly: true
  volumes:
    - name: secrets
      secret:                               # volume alimenté par un Secret
        secretName: mysql-secrets           # secretName (et non name comme pour configMap)
        defaultMode: 0400                   # droits des fichiers : lecture par le propriétaire seul
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f mysql.yaml
kubectl wait --for=condition=Ready pod/mysql --timeout=120s
kubectl exec mysql -- ls -l /etc/secrets/
kubectl exec mysql -- sh -c 'mysql -uappli -p"$MYSQL_PASSWORD" -e "SHOW DATABASES;"'
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
lrwxrwxrwx 1 root root 20 Nov 26 11:40 root-password -> ..data/root-password
lrwxrwxrwx 1 root root 20 Nov 26 11:40 user-password -> ..data/user-password
Database
boutique
information_schema
performance_schema
```

---

## 5. Exercice

Le proxy doit aussi servir une page de maintenance.

1. Ajoutez à `proxy-config` une clé `maintenance.html` et un bloc `location = /maintenance` qui la sert (montez-la dans `/usr/share/nginx/html` avec `items` + `subPath`, ou dans un second volume).
2. Rendez la ConfigMap `app-config` **immuable**. Que se passe-t-il si vous tentez de la modifier ?
3. Quelle différence de comportement entre une ConfigMap montée en volume et une ConfigMap montée avec `subPath` ?

---

## 6. Nettoyage

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl delete namespace lab09
kubectl config set-context --current --namespace=default
```

---

## À retenir

| Injection | Mise à jour à chaud | Usage |
|---|---|---|
| `env` / `envFrom` | Non : redémarrage nécessaire | Paramètres simples |
| Volume ConfigMap / Secret | Oui (~1 min), sauf `subPath` | Fichiers de configuration, certificats |
| Secret | Encodé base64, pas chiffré | Mots de passe, clés, jetons |
