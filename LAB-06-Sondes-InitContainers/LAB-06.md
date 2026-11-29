<h1 align="center">LAB 06 — Sondes de santé et initContainers</h1>

<p align="center"><em>Faire savoir à Kubernetes si une application est démarrée, vivante et prête à recevoir du trafic.</em></p>

## Objectifs

À la fin de ce lab, vous saurez :

- expliquer pourquoi un Pod `Running` n'est pas forcément prêt ;
- configurer les sondes **startup**, **liveness** et **readiness** ;
- préparer un Pod avec un **initContainer** et un volume `emptyDir` ;
- diagnostiquer une sonde ou un initContainer en échec avec `describe`, `logs` et les événements.

---

## 1. Mise en situation

Vous déployez `atelier-web`, la vitrine d'une boutique en ligne. L'application met **20 secondes** à s'initialiser.
Elle ne doit recevoir aucune requête avant d'être prête, elle doit être redémarrée si elle se bloque, et retirée
du trafic, sans redémarrage, si elle devient temporairement indisponible.

### Environnement du lab

Le cluster Minikube de trois nœuds tourne dans la VM `k8s-lab`. Toutes les commandes s'exécutent dans la VM
(`vagrant ssh`), sauf mention contraire.

---

## 2. Notions théoriques

### 2.1 Les sondes de santé

`Running` signifie seulement que le processus du conteneur existe. Il ne dit pas si l'application a fini de
démarrer, si elle répond encore, ni si elle peut recevoir des requêtes. Pour le savoir, Kubernetes utilise des
**sondes** : des tests que le **kubelet** du nœud exécute régulièrement sur chaque conteneur.

| Sonde | Question posée | Si elle échoue |
|---|---|---|
| `startup` | Le démarrage est-il terminé ? | Le conteneur est redémarré une fois le budget épuisé |
| `liveness` | L'application est-elle toujours vivante ? | Le conteneur est redémarré |
| `readiness` | Peut-elle recevoir du trafic maintenant ? | Le Pod est retiré du Service, sans redémarrage |

Tant que la sonde startup n'a pas réussi, liveness et readiness sont en pause. On peut ainsi laisser beaucoup de
temps au démarrage sans ralentir ensuite la détection d'un blocage.

![Enchaînement des sondes startup, liveness et readiness](img/lab06-sondes.svg)

### 2.2 Trois façons de tester

| Méthode | Le kubelet… | Réussite si… |
|---|---|---|
| `httpGet` | envoie une requête HTTP au Pod | code HTTP entre 200 et 399 |
| `exec` | exécute une commande dans le conteneur | code de sortie `0` |
| `tcpSocket` | ouvre une connexion TCP | la connexion est acceptée |

![Les trois méthodes de test d'une sonde](img/lab06-methodes.svg)

### 2.3 Deux réglages à savoir calculer

`periodSeconds` fixe l'intervalle entre deux tests, `failureThreshold` le nombre d'échecs **consécutifs** tolérés.

- **Budget de démarrage** d'une sonde startup = `failureThreshold × periodSeconds`.
  Avec 10 × 5 s, l'application dispose de **50 s**.
- **Délai de détection** d'une liveness ≈ `failureThreshold × periodSeconds`.
  Avec 3 × 5 s, un blocage est détecté en **10 à 15 s**.

![periodSeconds, failureThreshold et délai de détection](img/lab06-reglages.svg)

### 2.4 L'initContainer

Un **initContainer** s'exécute **avant** les conteneurs de l'application et doit se terminer avec succès pour
qu'ils démarrent. Ici, il écrit les pages Web dans un volume `emptyDir`, un dossier vide créé avec le Pod et
partagé par ses conteneurs.

![Le Pod atelier-web](img/lab06-fig2.svg)

### 2.5 Readiness : prêt à recevoir du trafic

Un Service n'envoie des requêtes qu'aux Pods prêts. Quand la sonde readiness échoue, le Pod reste en vie mais
sort de la liste des destinations du Service (ses EndpointSlices, LAB 10) : les utilisateurs ne voient pas
d'erreur, le trafic va aux autres Pods. Quand la sonde réussit de nouveau, le Pod revient automatiquement.
C'est ce qui permet les mises à jour sans coupure (LAB 12).

![Un Pod non prêt est retiré du Service](img/lab06-service-readiness.svg)

---

## 3. Énoncé

Dans un namespace dédié `lab06` :

1. Déployez `atelier-web` (Deployment de 2 réplicas et Service `atelier-service`) avec un initContainer qui
   prépare les pages Web et les trois sondes startup, liveness et readiness.
2. Observez le démarrage d'un Pod et le rôle de la sonde startup.
3. Simulez un blocage de l'application et constatez le redémarrage du conteneur par la liveness.
4. Rendez un Pod indisponible et constatez qu'il est retiré du Service, sans redémarrage, par la readiness.
5. Diagnostiquez deux pannes d'initContainer : un échec, puis une attente sans fin.

---

## 4. Réalisation pas à pas

### Étape 1 — Vérifier le cluster et préparer l'espace de travail

Vérifiez que les trois nœuds sont prêts :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl get nodes
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME           STATUS   ROLES           AGE   VERSION
minikube       Ready    control-plane   3d    v1.36.0
minikube-m02   Ready    worker          3d    v1.36.0
minikube-m03   Ready    worker          3d    v1.36.0
```

Créez le namespace du lab, faites-en le namespace par défaut et placez-vous dans le répertoire de travail :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl create namespace lab06
kubectl config set-context --current --namespace=lab06
mkdir -p ~/lab06 && cd ~/lab06
```

La commande `kubectl config view --minify | grep namespace` doit afficher `lab06`.

### Étape 2 — Déployer atelier-web

Créez le fichier avec `nano atelier-web.yaml`. Les commentaires repèrent les éléments propres à ce lab.

$\color{#8250df}{\textsf{Fichier}}$ [`atelier-web.yaml`](manifestes/atelier-web.yaml)

```yaml
apiVersion: apps/v1                     # groupe d'API « apps » (contrôleurs)
kind: Deployment                        # contrôleur qui maintient N Pods identiques
metadata:
  name: atelier-web
spec:
  replicas: 2                           # nombre de Pods désirés
  selector:                             # Pods gérés par ce Deployment
    matchLabels:                        # correspondance exacte sur les labels
      app: atelier-web
  template:                             # modèle des Pods à créer
    metadata:                           # labels des Pods : doivent correspondre au selector
      labels:
        app: atelier-web
    spec:
      volumes:
        - name: contenu
          emptyDir: {}                  # dossier partagé, vide à la création du Pod
      initContainers:                   # (1) s'exécute avant nginx, puis s'arrête
        - name: preparer-site
          image: busybox:1.36
          command: ["sh", "-c"]
          args:                         # arguments de command ; « | » = script multiligne
            - |
              echo "<h1>Boutique</h1><p>Servi par : $(hostname)</p>" > /contenu/index.html
              touch /contenu/ready.html
          volumeMounts:
            - name: contenu
              mountPath: /contenu
      containers:
        - name: nginx                   # (2) l'application
          image: nginx:1.28-alpine
          ports:
            - containerPort: 80
          volumeMounts:
            - name: contenu
              mountPath: /usr/share/nginx/html
          command: ["sh", "-c"]
          args:                         # simule 20 s d'initialisation
            - |
              rm -f /usr/share/nginx/html/startup.html
              (sleep 20; touch /usr/share/nginx/html/startup.html) &
              exec nginx -g 'daemon off;'
          startupProbe:                 # démarrage terminé ? (suspend les 2 autres sondes)
            httpGet: { path: /startup.html, port: 80 }   # test HTTP : succès si code 200-399
            periodSeconds: 5            # intervalle entre deux tests
            failureThreshold: 10        # budget : 10 x 5 s = 50 s
          livenessProbe:                # toujours vivante ? sinon redémarrage du conteneur
            exec:                       # test par commande : succès si code retour 0
              command: ["sh", "-c", "test -f /usr/share/nginx/html/startup.html"]
            periodSeconds: 5
            failureThreshold: 3
          readinessProbe:               # prête ? sinon retirée des endpoints du Service
            httpGet: { path: /ready.html, port: 80 }
            periodSeconds: 3
            failureThreshold: 1
---                                     # séparateur : plusieurs objets dans un même fichier
apiVersion: v1
kind: Service                           # point d'accès stable (IP + nom DNS) vers des Pods
metadata:
  name: atelier-service
spec:
  selector:                             # Pods ciblés par leurs labels (pas de matchLabels ici)
    app: atelier-web
  ports:
    - port: 80                          # port exposé par le Service
      targetPort: 80                    # port du conteneur visé
```

> **Info** — Le script de nginx supprime `startup.html` au démarrage puis le recrée 20 s plus tard : c'est notre
> application « lente à démarrer ». La sonde startup attend ce fichier ; la liveness vérifie qu'il est toujours là ;
> la readiness teste `ready.html`, écrit par l'initContainer.

Appliquez le manifeste et suivez les Pods en continu (`Ctrl+C` pour quitter) :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f atelier-web.yaml
kubectl get pods -w
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME                           READY   STATUS            RESTARTS   AGE
atelier-web-7c9d8b6f5d-4kq2x   0/1     Init:0/1          0          1s
atelier-web-7c9d8b6f5d-4kq2x   0/1     PodInitializing   0          3s
atelier-web-7c9d8b6f5d-4kq2x   0/1     Running           0          4s
atelier-web-7c9d8b6f5d-4kq2x   1/1     Running           0          27s
```

Le Pod reste `Running 0/1` une vingtaine de secondes : nginx tourne déjà, mais Kubernetes attend la fin du
démarrage pour lui envoyer du trafic.

![Chronologie du démarrage d'un Pod atelier-web](img/lab06-fig3.svg)

Créez maintenant un Pod client et interrogez le Service six fois :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl run client --image=busybox:1.36 --restart=Never -- sleep 7200
kubectl exec client -- sh -c 'for i in 1 2 3 4 5 6; do wget -qO- http://atelier-service; echo; done'
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
<h1>Boutique</h1><p>Servi par : atelier-web-7c9d8b6f5d-4kq2x</p>
<h1>Boutique</h1><p>Servi par : atelier-web-7c9d8b6f5d-p8wzn</p>
...
```

Les deux Pods sont `1/1` et les réponses citent les deux noms de Pods.

### Étape 3 — Observer la sonde startup

Supprimez l'un des deux Pods : le Deployment en recrée un aussitôt. Lisez les événements du nouveau Pod pendant
son démarrage.

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl delete $(kubectl get pods -l app=atelier-web -o name | head -1)
POD=$(kubectl get pods -l app=atelier-web --sort-by=.metadata.creationTimestamp -o name | tail -1)
kubectl describe $POD | sed -n '/Events:/,$p'
```

La deuxième ligne range le nom du Pod le plus récent dans la variable `POD`, réutilisée dans la suite du lab.

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
Events:
  Type     Reason     Age   From      Message
  Normal   Started    9s    kubelet   Started container preparer-site
  Normal   Started    7s    kubelet   Started container nginx
  Warning  Unhealthy  2s    kubelet   Startup probe failed: HTTP probe failed with statuscode: 404
```

Quelques échecs 404 sont normaux : ils sont comptés dans le budget de 10. Après 25 s environ, les échecs
s'arrêtent et le Pod devient `1/1`, sans redémarrage.

> **Attention** — Si l'application met plus longtemps à démarrer que le budget, elle est tuée avant d'avoir fini,
> puis redémarre… et recommence : une boucle sans fin. Mesurez le temps de démarrage réel et prévoyez une marge
> d'au moins 50 %.

### Étape 4 — Simuler un blocage : liveness

Supprimer `startup.html` fait échouer la liveness, exactement comme une application bloquée. Suivez les Pods dans
un second terminal (`kubectl get pods -w`), puis :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl exec $POD -c nginx -- rm /usr/share/nginx/html/startup.html
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME                           READY   STATUS    RESTARTS      AGE
atelier-web-7c9d8b6f5d-x7r4m   1/1     Running   0             3m
atelier-web-7c9d8b6f5d-x7r4m   0/1     Running   1 (1s ago)    3m
atelier-web-7c9d8b6f5d-x7r4m   1/1     Running   1 (24s ago)   3m
```

Environ 15 s plus tard, `RESTARTS` passe à 1. Le conteneur redémarré rejoue sa sonde startup, d'où les 20 s en
`0/1`. Pour confirmer la cause :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl describe $POD | grep -i liveness
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
    Liveness:   exec [sh -c test -f /usr/share/nginx/html/startup.html] delay=0s timeout=1s period=5s #success=1 #failure=3
  Normal   Killing    40s   kubelet   Container nginx failed liveness probe, will be restarted
```

> **Info** — C'est le conteneur qui redémarre, pas le Pod : le nom, l'adresse IP et le volume restent les mêmes.
> Pour lire les journaux de l'instance tuée, utilisez `kubectl logs $POD -c nginx --previous`.

### Étape 5 — Retirer un Pod du trafic : readiness

Cette fois, supprimez `ready.html`. La readiness échoue au test suivant, soit en moins de 3 s.

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl exec $POD -c nginx -- rm /usr/share/nginx/html/ready.html
kubectl get pods -l app=atelier-web
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME                           READY   STATUS    RESTARTS     AGE
atelier-web-7c9d8b6f5d-p8wzn   1/1     Running   0            12m
atelier-web-7c9d8b6f5d-x7r4m   0/1     Running   1 (5m ago)   6m
```

Le conteneur tourne toujours et `RESTARTS` n'a pas bougé. Vérifiez où va le trafic :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl exec client -- sh -c 'for i in 1 2 3 4 5 6; do wget -qO- http://atelier-service; echo; done'
kubectl get endpointslices -l kubernetes.io/service-name=atelier-service \
  -o jsonpath='{range .items[*].endpoints[*]}{.targetRef.name}{"  ready="}{.conditions.ready}{"\n"}{end}'
```

La seconde commande liste chaque Pod du Service avec son état `ready`.

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
atelier-web-7c9d8b6f5d-p8wzn  ready=true
atelier-web-7c9d8b6f5d-x7r4m  ready=false
```

Toutes les réponses viennent désormais du seul Pod prêt.

![Ce qui se passe entre l'échec de la sonde et le retrait du trafic](img/lab06-fig4.svg)

Rétablissez le Pod :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl exec $POD -c nginx -- touch /usr/share/nginx/html/ready.html
kubectl wait --for=condition=Ready $POD --timeout=30s
```

Le Pod revient à `1/1`, l'EndpointSlice affiche `ready=true` pour les deux Pods et le Service répond de nouveau
avec les deux noms.

![Liveness ou readiness : deux conséquences très différentes](img/lab06-fig5.svg)

### Étape 6 — Diagnostiquer un initContainer

Un initContainer peut bloquer un Pod de deux façons : il **échoue**, ou il **attend** sans fin.

#### 6.1 Il échoue

$\color{#8250df}{\textsf{Fichier}}$ [`panne-init-erreur.yaml`](manifestes/panne-init-erreur.yaml)

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: init-erreur
  labels:
    scenario: panne-init
spec:
  initContainers:
    - name: charger-config
      image: busybox:1.36
      command:                          # liste YAML verticale, équivalente à ["sh", "-c", "…"]
        - sh
        - -c
        - |
          echo "Lecture de /config/app.conf"
          test -f /config/app.conf || { echo "ERREUR : fichier de configuration introuvable" >&2; exit 1; }
  containers:
    - name: web
      image: nginx:1.28-alpine
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f panne-init-erreur.yaml
kubectl get pod init-erreur          # Init:Error, puis Init:CrashLoopBackOff
kubectl logs init-erreur -c charger-config
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
Lecture de /config/app.conf
ERREUR : fichier de configuration introuvable
```

Le conteneur `web` ne démarre jamais : l'initContainer joue son rôle de garde-fou. Supprimez le Pod :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl delete pod init-erreur
```

#### 6.2 Il attend une dépendance

$\color{#8250df}{\textsf{Fichier}}$ [`panne-init-attente.yaml`](manifestes/panne-init-attente.yaml)

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: init-attente
  labels:
    scenario: panne-init
spec:
  initContainers:
    - name: attendre-db
      image: busybox:1.36
      command:
        - sh
        - -c
        - |
          until nslookup atelier-db.lab06.svc.cluster.local > /dev/null 2>&1; do
            echo "atelier-db introuvable, nouvel essai dans 3 s"
            sleep 3
          done
          echo "atelier-db résolu : démarrage autorisé"
  containers:
    - name: web
      image: nginx:1.28-alpine
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f panne-init-attente.yaml
kubectl logs init-attente -c attendre-db --tail=2        # le Pod reste en Init:0/1
kubectl create service clusterip atelier-db --tcp=3306:3306
kubectl get pod init-attente -w                          # passe à Running en quelques secondes
```

La création du Service rend le nom `atelier-db` résolvable : la boucle se termine et le Pod démarre.

> **Astuce** — Pour un Pod bloqué, partez toujours de la colonne `STATUS` :
> `Init:…` → `kubectl logs <pod> -c <init>` ;
> `RESTARTS` qui augmente → `kubectl describe` puis `logs --previous` ;
> `Running 0/1` → cherchez `Readiness probe failed` dans `kubectl describe`.

---

## 5. Exercice : l'application boutique

Déployez seul l'application `boutique` dans le namespace `lab06` :

| N° | Exigence |
|---|---|
| E1 | Deployment `boutique`, 3 réplicas, image `nginx:1.28-alpine` |
| E2 | Un initContainer écrit `index.html`, `healthz.html` et `ready.html` dans un `emptyDir` |
| E3 | Sonde startup `httpGet` sur `/healthz.html`, budget d'au moins 60 s |
| E4 | Sonde liveness `tcpSocket` sur le port 80 |
| E5 | Sonde readiness `httpGet` sur `/ready.html` |
| E6 | Service ClusterIP `boutique` sur le port 80 |

Puis : rendez un Pod indisponible sans le redémarrer, montrez l'effet sur l'EndpointSlice, et rétablissez-le.

**Questions**

1. Quelle sonde provoque un redémarrage ? Laquelle n'en provoque jamais ?
2. Pourquoi utiliser une sonde startup plutôt qu'un long `initialDelaySeconds` sur la liveness ?
3. Pourquoi ne faut-il pas tester une base de données externe dans une sonde liveness ?
4. Quelle limite présente la sonde `tcpSocket` de l'exigence E4 ?

> **Astuce** — Validez votre manifeste sans rien créer avec `kubectl apply -f boutique.yaml --dry-run=server`.

---

## 6. Nettoyage

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl delete namespace lab06                     # supprime tout le contenu du lab
kubectl config set-context --current --namespace=default
```

---

## À retenir

| Mécanisme | Rôle | En cas d'échec |
|---|---|---|
| startup | Protéger le démarrage | Redémarrage une fois le budget épuisé |
| liveness | Détecter un blocage | Redémarrage du conteneur |
| readiness | Contrôler le trafic | Retrait du Service, sans redémarrage |
| initContainer | Préparer avant l'application | L'application ne démarre pas |
