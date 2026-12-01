<h1 align="center">LAB 19 — Helm et supervision : Prometheus et Grafana</h1>

<p align="center"><em>Installer, configurer et mettre à jour des applications complètes avec Helm, puis superviser le cluster avec la pile kube-prometheus-stack.</em></p>

---

# Objectifs pédagogiques

À la fin de ce laboratoire, vous serez capable de :

- expliquer les notions de chart, release, repository et values ;
- créer un chart, l'installer, le mettre à jour et revenir en arrière ;
- installer la pile de supervision `kube-prometheus-stack` depuis un dépôt public ;
- personnaliser une installation avec un fichier `values.yaml` et exposer Grafana ;
- lire les métriques du cluster dans Grafana et interroger Prometheus.

# 1. Mise en situation

Les manifestes du projet se multiplient : un fichier par objet, des valeurs recopiées partout. Vous allez les **empaqueter** avec Helm, puis installer en une commande une pile de supervision de plusieurs dizaines d'objets, que vous n'auriez jamais écrite à la main.

# 2. Notions théoriques

## 2.1 Helm, le gestionnaire de paquets de Kubernetes

Une application réelle compte des dizaines de manifestes, et les mêmes valeurs (nom, image, nombre de réplicas) y reviennent partout et changent d'un environnement à l'autre. **Helm** les empaquette en un **chart** : des **modèles** de manifestes avec des trous, et un fichier de **valeurs** qui les remplit.

![Un chart et des valeurs donnent des manifestes ; chaque installation devient une release versionnée](img/lab19-fig1.svg)

Helm apporte trois choses :

- la **réutilisation** : le même chart pour dev, recette et prod ;
- le **partage** : des milliers de charts publics, dont la pile de supervision de ce lab ;
- l'**historique** : chaque `upgrade` crée une révision, et `rollback` y revient.

| Notion | Définition |
|---|---|
| Chart | Paquet : modèles de manifestes (`templates/`) + valeurs par défaut (`values.yaml`) |
| Values | Paramètres qui remplissent les modèles ; surchargés par `-f` ou `--set` |
| Release | Une installation d'un chart dans un cluster, avec un nom et un historique |
| Repository | Serveur HTTP ou registre OCI qui distribue des charts |

## 2.2 Superviser un cluster avec Prometheus

**Prometheus** est la référence de la supervision dans l'écosystème Kubernetes. Il **va chercher** (scrape) à intervalle régulier les métriques exposées en HTTP par les composants, les stocke en **séries temporelles** et permet de les interroger avec le langage **PromQL**. **Grafana** les affiche en tableaux de bord, **Alertmanager** envoie les alertes.

![Les composants de la pile kube-prometheus-stack](img/lab19-fig2.svg)

| Source de métriques | Exemples |
|---|---|
| node-exporter (DaemonSet) | CPU, mémoire, disque, réseau de chaque nœud |
| kube-state-metrics | Réplicas disponibles, Pods en échec, états des objets |
| kubelet / cAdvisor | Consommation de chaque conteneur |
| Votre application | Requêtes, erreurs, durées, sur `/metrics` |

L'**opérateur Prometheus** traduit des objets `ServiceMonitor` en configuration : superviser une nouvelle application revient à créer un objet de plus.

# 3. Énoncé

Dans la VM `k8s-lab` :

1. Vérifiez que Helm est installé.
2. Créez un chart `webapp`, installez-le avec vos propres valeurs, mettez-le à jour puis revenez à la première révision.
3. Installez la pile de supervision `kube-prometheus-stack` depuis son dépôt public, avec un fichier de valeurs adapté au labo.
4. Explorez les tableaux de bord de Grafana, puis interrogez Prometheus en PromQL.

# 4. Réalisation

## 4.1 Vérifier Helm

**Objectif** — S'assurer que Helm est disponible dans la VM.

**Commandes**

```bash
helm version --short          # installé par le provisionnement de la VM
# sinon : curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-4 | bash
```

**Résultat attendu**

```text
v4.x.x+g…
```

## 4.2 Créer un chart et observer ses modèles

**Objectif** — Générer le chart `webapp` et voir comment un modèle lit ses valeurs.

**Commandes**

```bash
mkdir -p ~/lab19 && cd ~/lab19

# Créer le chart et lister ses fichiers
helm create webapp
find webapp -type f | sort

# Repérer les valeurs dans les modèles, puis afficher un rendu sans rien installer
grep -n "replicaCount\|image.repository\|service.type" webapp/templates/*.yaml | head -5
helm template demo ./webapp --set replicaCount=3 | grep -A2 "kind: Deployment"
```

**Résultat attendu** (liste des fichiers)

```text
webapp/.helmignore
webapp/Chart.yaml
webapp/templates/NOTES.txt
webapp/templates/_helpers.tpl
webapp/templates/deployment.yaml
webapp/templates/hpa.yaml
webapp/templates/ingress.yaml
webapp/templates/service.yaml
webapp/templates/serviceaccount.yaml
...
webapp/values.yaml
```

## 4.3 Installer le chart avec ses propres valeurs

**Objectif** — Adapter les valeurs par défaut à notre contexte, dans un fichier séparé, puis installer la release `vitrine`.

### Fichier [`valeurs-dev.yaml`](manifestes/valeurs-dev.yaml)

```yaml
replicaCount: 2        # fichier de valeurs Helm, pas un objet Kubernetes : remplit spec.replicas
image:                 # le template assemble image: <repository>:<tag>
  repository: traefik/whoami
  tag: v1.10.1
service:               # paramètres du Service généré par le chart
  type: NodePort
  port: 80
resources:             # recopié tel quel dans resources du conteneur
  requests:
    cpu: 50m
    memory: 32Mi
```

**Commandes**

```bash
helm lint ./webapp
helm install vitrine ./webapp -n lab19 --create-namespace -f valeurs-dev.yaml
helm list -n lab19
kubectl get deploy,svc -n lab19
```

**Résultat attendu**

```text
NAME     NAMESPACE   REVISION   STATUS     CHART          APP VERSION
vitrine  lab19       1          deployed   webapp-0.1.0   1.16.0
NAME                             READY   UP-TO-DATE   AVAILABLE
deployment.apps/vitrine-webapp   2/2     2            2
NAME                     TYPE       CLUSTER-IP     PORT(S)
service/vitrine-webapp   NodePort   10.99.71.12    80:3xxxx/TCP
```

## 4.4 Mettre à jour puis revenir en arrière

**Objectif** — Créer une nouvelle révision, puis revenir à la première.

**Commandes**

```bash
helm upgrade vitrine ./webapp -n lab19 -f valeurs-dev.yaml --set replicaCount=4
helm history vitrine -n lab19
helm rollback vitrine 1 -n lab19
kubectl get deploy vitrine-webapp -n lab19
```

**Résultat attendu**

```text
REVISION   STATUS       CHART          DESCRIPTION
1          superseded   webapp-0.1.0   Install complete
2          superseded   webapp-0.1.0   Upgrade complete
3          deployed     webapp-0.1.0   Rollback to 1
NAME             READY   UP-TO-DATE   AVAILABLE
vitrine-webapp   2/2     2            2
```

**À retenir** — Un rollback crée une nouvelle révision (3) qui reprend la configuration de la révision 1.

> **Info** — `helm get values vitrine -n lab19` affiche les valeurs utilisées, `helm get manifest` les objets réellement envoyés. Helm conserve l'historique de chaque release dans des Secrets du namespace (`kubectl get secrets -n lab19 -l owner=helm`).

## 4.5 Installer la supervision

**Objectif** — Installer `kube-prometheus-stack` (Prometheus, Alertmanager, Grafana, node-exporter, kube-state-metrics et l'opérateur Prometheus) avec des valeurs adaptées au labo.

### Fichier [`monitoring-values.yaml`](manifestes/monitoring-values.yaml)

```yaml
grafana:                         # valeurs transmises au sous-chart Grafana
  service:
    type: NodePort
    nodePort: 31005              # Grafana joignable depuis la VM
  adminPassword: Formation2026   # à placer dans un Secret en production
prometheus:                      # valeurs du serveur Prometheus
  service:
    type: NodePort
    nodePort: 31090
  prometheusSpec:                # recopié dans l'objet Prometheus (ressource personnalisée de l'opérateur)
    retention: 12h               # labo : faible conservation
    resources:
      requests: { cpu: 200m, memory: 400Mi }
alertmanager:                    # valeurs d'Alertmanager
  alertmanagerSpec:              # recopié dans l'objet Alertmanager
    resources:
      requests: { cpu: 20m, memory: 32Mi }
# Composants du control plane (Minikube comme kubeadm) : ils écoutent sur 127.0.0.1,
# Prometheus ne peut pas les interroger sans reconfiguration.
kubeControllerManager: { enabled: false }   # enabled: false désactive la supervision de ce composant
kubeScheduler: { enabled: false }
kubeEtcd: { enabled: false }
```

**Commandes**

```bash
# Déclarer le dépôt et consulter les valeurs disponibles
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update
helm show values prometheus-community/kube-prometheus-stack > valeurs-completes.yaml
wc -l valeurs-completes.yaml            # plusieurs milliers de lignes : on ne surcharge que l'utile

# Installer avec nos valeurs
helm install prometheus prometheus-community/kube-prometheus-stack \
  -n monitoring --create-namespace -f monitoring-values.yaml

# Ctrl+C quand tout est Running (2 à 4 min)
kubectl -n monitoring get pods -w
kubectl -n monitoring get svc | grep NodePort
```

**Résultat attendu**

```text
alertmanager-prometheus-kube-prometheus-alertmanager-0   2/2   Running
prometheus-grafana-6f8b5d7c9-x2k4p                       3/3   Running
prometheus-kube-prometheus-operator-7d9f8c6b5-m8q2w      1/1   Running
prometheus-kube-state-metrics-5c7b9d8f4-p4n7z            1/1   Running
prometheus-prometheus-kube-prometheus-prometheus-0       2/2   Running
prometheus-prometheus-node-exporter-8kq2x                1/1   Running
...
prometheus-grafana                        NodePort   10.106.4.21    80:31005/TCP
prometheus-kube-prometheus-prometheus     NodePort   10.98.31.7     9090:31090/TCP,8080:3xxxx/TCP
```

> **Attention** — La pile consomme environ 1,5 Go de mémoire, répartis sur les deux workers de 2 Go. Fermez les applications des labs précédents, et désinstallez la pile à la fin du lab (`helm uninstall prometheus -n monitoring`).

## 4.6 Explorer Grafana

**Objectif** — Ouvrir Grafana depuis Windows et observer les tableaux de bord réagir à une charge.

**Commandes**

```bash
# Publier Grafana vers Windows
kubectl -n monitoring port-forward --address 0.0.0.0 svc/prometheus-grafana 3000:80 > /dev/null &

# Mot de passe admin, aussi stocké dans le Secret créé par le chart
kubectl -n monitoring get secret prometheus-grafana -o jsonpath='{.data.admin-password}' | base64 -d; echo

# Générer de la charge pour voir les courbes réagir
kubectl -n lab19 run charge --image=busybox:1.36 -- sh -c "while true; do wget -qO- http://vitrine-webapp > /dev/null; done"
```

Ouvrir `http://192.168.56.10:3000`, utilisateur `admin`, mot de passe `Formation2026`. Dans **Dashboards**, ouvrir :

| Tableau de bord | Ce qu'il montre |
|---|---|
| Kubernetes / Compute Resources / Cluster | CPU et mémoire par namespace |
| Kubernetes / Compute Resources / Namespace (Pods) | Consommation de chaque Pod d'un namespace |
| Node Exporter / Nodes | Disque, réseau, charge de chaque VM |

**Résultat attendu** — Le mot de passe affiché est `Formation2026` ; les courbes du namespace `lab19` montent pendant la charge.

## 4.7 Interroger Prometheus en PromQL

**Objectif** — Interroger Prometheus directement, dans **Explore** (Grafana) ou par un second relais.

**Commandes**

```bash
# Second relais, puis ouvrir http://192.168.56.10:9090
kubectl -n monitoring port-forward --address 0.0.0.0 svc/prometheus-kube-prometheus-prometheus 9090:9090 &
```

### Fichier [`requetes-promql.txt`](manifestes/requetes-promql.txt)

```text
up                                                         # cibles supervisées : 1 = OK
sum by (namespace) (rate(container_cpu_usage_seconds_total[2m]))
kube_deployment_status_replicas_available{namespace="lab19"}
sum by (node) (node_memory_MemAvailable_bytes) / 1024^3   # mémoire libre (Gio)
```

**À retenir** — Prometheus **va chercher** (scrape) les métriques sur chaque cible toutes les 30 s.

> **Info** — Les objets `ServiceMonitor` et `PodMonitor`, créés par le chart, indiquent à Prometheus quoi interroger : pour superviser votre propre application, vous créez un `ServiceMonitor`.

# 5. Exercice

1. Modifiez `monitoring-values.yaml` pour fixer la rétention à 24 h, puis appliquez avec `helm upgrade`. Vérifiez avec `helm get values`.
2. Dans votre chart `webapp`, ajoutez une valeur `message` affichée par une variable d'environnement `WHOAMI_NAME` du conteneur, puis installez une seconde release `vitrine-prod` avec `message: PROD` et 3 réplicas.
3. Quelle différence entre `helm upgrade --install` et `helm install` ? Pourquoi l'utilise-t-on dans les pipelines CI/CD ?

# 6. Nettoyage

**Objectif** — Désinstaller les releases et supprimer les namespaces.

**Commandes**

```bash
helm uninstall vitrine vitrine-prod -n lab19
kubectl delete namespace lab19
helm uninstall prometheus -n monitoring          # facultatif : gardez-le si la mémoire le permet
kubectl delete namespace monitoring
```

> **Attention** — `helm uninstall` ne supprime pas les CRD installées par le chart (`kubectl get crd | grep monitoring.coreos.com`). C'est volontaire : supprimer une CRD supprime tous les objets de ce type dans le cluster.

# 7. Synthèse

| Commande | Effet |
|---|---|
| `helm repo add / update` | Déclarer / rafraîchir un dépôt de charts |
| `helm install <release> <chart> -f valeurs.yaml` | Installer avec des valeurs personnalisées |
| `helm upgrade` / `helm rollback` / `helm history` | Mettre à jour / revenir / lister les révisions |
| `helm template` / `helm lint` | Voir le rendu / vérifier un chart sans rien installer |
