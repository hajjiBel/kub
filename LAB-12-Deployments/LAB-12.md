<h1 align="center">LAB 12 — Déployer et mettre à jour : les Deployments</h1>

<p align="center"><em>Changer la version d'une application sans l'arrêter, et revenir en arrière si ça se passe mal. C'est l'objet que vous utiliserez tous les jours.</em></p>

---

# Objectifs pédagogiques

À la fin de ce laboratoire, vous serez capable de :

- créer un Deployment et expliquer sa relation avec les ReplicaSets ;
- réaliser une mise à jour progressive (rolling update) sans coupure ;
- consulter l'historique, détecter un déploiement en échec et revenir en arrière ;
- régler `maxSurge`, `maxUnavailable` et choisir entre `RollingUpdate` et `Recreate` ;
- déployer une application en deux tiers : Node.js et MongoDB.

# 1. Mise en situation

Le site `vitrine` tourne en nginx 1.27. La version 1.28 doit être déployée **en pleine journée**, sans coupure. Le déploiement suivant, raté, devra être annulé en moins d'une minute.

# 2. Notions théoriques

## 2.1 Le Deployment

Un **Deployment** est l'objet utilisé pour toute application **sans état** (site Web, API). Il décrit le modèle de Pod et le nombre de réplicas, comme un ReplicaSet, et ajoute ce qui manque à ce dernier : la **mise à jour progressive** et l'**historique des versions**.

![Le Deployment pilote un ReplicaSet par version ; chaque ReplicaSet pilote ses Pods](img/lab12-fig1.svg)

À chaque modification du modèle de Pod (image, variables, ressources…), le Deployment crée un **nouveau ReplicaSet** (une nouvelle révision) et transfère progressivement les Pods de l'ancien vers le nouveau. Changer seulement `replicas` ne crée pas de révision.

## 2.2 La mise à jour progressive (rolling update)

La stratégie `RollingUpdate` remplace les Pods **par petits lots**, en n'arrêtant un ancien Pod que lorsqu'un nouveau est **prêt** (sonde readiness, LAB 06). Deux réglages fixent le rythme :

![Déroulé d'une mise à jour de 4 Pods avec maxSurge 1 et maxUnavailable 0](img/lab12-fig2.svg)

| Réglage | Signification | Effet |
|---|---|---|
| `maxSurge` | Pods en plus du nombre voulu pendant la mise à jour | Plus élevé = plus rapide, plus de ressources |
| `maxUnavailable` | Pods voulus qui peuvent manquer | 0 = aucune perte de capacité |

| Stratégie | Comportement | Quand ? |
|---|---|---|
| `RollingUpdate` | Remplacement progressif, sans coupure | Cas général, versions compatibles |
| `Recreate` | Tous les anciens Pods arrêtés, puis les nouveaux démarrés | Deux versions ne peuvent pas coexister (schéma de base, volume RWO) |

## 2.3 Révision et rollback

Chaque révision est un ReplicaSet conservé (jusqu'à `revisionHistoryLimit`). Un **rollback** n'est pas une restauration de sauvegarde : c'est une nouvelle mise à jour progressive vers le modèle d'une révision précédente, qui devient la révision la plus récente.

# 3. Énoncé

Dans un namespace dédié `lab12` :

1. Créez le Deployment `vitrine` (4 réplicas, nginx 1.27) et son Service NodePort.
2. Passez `vitrine` en nginx 1.28 par une mise à jour progressive, en vérifiant qu'aucune requête n'est perdue.
3. Déployez une image inexistante et constatez que le site continue de fonctionner.
4. Consultez l'historique des révisions et revenez en arrière.
5. Testez les autres opérations : mise à l'échelle, redémarrage, pause et reprise d'un déploiement.

# 4. Réalisation

## 4.1 Créer le Deployment

**Objectif** — Déployer `vitrine` en 4 réplicas nginx 1.27, exposé par un Service NodePort.

### Fichier [`vitrine.yaml`](manifestes/vitrine.yaml)

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: vitrine
  annotations:                       # métadonnées libres, jamais utilisées pour sélectionner
    kubernetes.io/change-cause: "v1 : nginx 1.27"   # affiché dans l'historique
spec:
  replicas: 4
  revisionHistoryLimit: 5            # anciens ReplicaSets conservés pour le rollback
  selector:
    matchLabels:
      app: vitrine
  strategy:                          # façon de remplacer les Pods lors d'une mise à jour
    type: RollingUpdate              # remplacement progressif (valeur par défaut)
    rollingUpdate:                   # réglages du remplacement progressif
      maxSurge: 1                    # au plus 1 Pod en plus pendant la mise à jour
      maxUnavailable: 0              # aucun Pod indisponible toléré : jamais moins de 4 Pods prêts
  template:
    metadata:
      labels:
        app: vitrine
    spec:
      containers:
        - name: nginx
          image: nginx:1.27-alpine
          readinessProbe:            # un Pod ne reçoit du trafic qu'une fois prêt
            httpGet: { path: /, port: 80 }
            periodSeconds: 2
---
apiVersion: v1
kind: Service
metadata:
  name: vitrine
spec:
  type: NodePort
  selector:
    app: vitrine
  ports:
    - port: 80                       # targetPort omis : il prend la valeur de port
      nodePort: 31200
```

**Commandes**

```bash
# Namespace de travail et répertoire du lab
kubectl create namespace lab12
kubectl config set-context --current --namespace=lab12
mkdir -p ~/lab12 && cd ~/lab12

# Déployer et vérifier le Deployment, son ReplicaSet et ses Pods
kubectl apply -f vitrine.yaml
kubectl get deploy,rs,pods -l app=vitrine
```

**Résultat attendu**

```text
NAME                      READY   UP-TO-DATE   AVAILABLE   AGE
deployment.apps/vitrine   4/4     4            4           12s
NAME                                 DESIRED   CURRENT   READY   AGE
replicaset.apps/vitrine-6c9f4d7b8d   4         4         4       12s
```

## 4.2 Mettre à jour sans coupure

**Objectif** — Passer `vitrine` en nginx 1.28 en observant le trafic et les ReplicaSets. Ouvrir **trois terminaux** sur `minikube`.

**Commandes**

```bash
# Terminal 2 : trafic continu (affiche le code HTTP de chaque requête)
while true; do curl -s -o /dev/null -w "%{http_code} " http://192.168.49.2:31200; sleep 0.3; done

# Terminal 3 : observation des ReplicaSets
kubectl get rs -n lab12 -l app=vitrine -w

# Terminal 1 : mise à jour, cause enregistrée dans l'historique, suivi
kubectl set image deployment/vitrine nginx=nginx:1.28-alpine
kubectl annotate deployment/vitrine kubernetes.io/change-cause="v2 : nginx 1.28" --overwrite
kubectl rollout status deployment/vitrine
```

**Résultat attendu**

```text
Waiting for deployment "vitrine" rollout to finish: 1 out of 4 new replicas have been updated...
Waiting for deployment "vitrine" rollout to finish: 2 out of 4 new replicas have been updated...
...
deployment "vitrine" successfully rolled out
```

- Le terminal 2 n'affiche que des `200` : aucune requête perdue.
- Le terminal 3 montre le nouveau ReplicaSet monter de 0 à 4 pendant que l'ancien descend de 4 à 0, **un Pod à la fois**.

> **Info** — L'ancien ReplicaSet n'est pas supprimé : il reste à 0 réplica. C'est lui que le rollback réutilisera.

## 4.3 Déployer une version en échec

**Objectif** — Déployer une image inexistante et constater que le site continue de fonctionner.

**Commandes**

```bash
kubectl set image deployment/vitrine nginx=nginx:1.29-introuvable
kubectl annotate deployment/vitrine kubernetes.io/change-cause="v3 : image erronée" --overwrite
kubectl rollout status deployment/vitrine --timeout=40s
kubectl get pods -l app=vitrine
```

**Résultat attendu**

```text
error: timed out waiting for the condition
NAME                       READY   STATUS             RESTARTS   AGE
vitrine-7d5b8c9f6-2kq4x    1/1     Running            0          4m
vitrine-7d5b8c9f6-8mz7p    1/1     Running            0          4m
vitrine-7d5b8c9f6-c4w9n    1/1     Running            0          4m
vitrine-7d5b8c9f6-x8tq2    1/1     Running            0          4m
vitrine-84f6d9c7b-jq5ls    0/1     ImagePullBackOff   0          40s
```

**À retenir** — Grâce à `maxUnavailable: 0`, les 4 Pods en 1.28 sont **intacts** : le site fonctionne toujours (terminal 2). Le déploiement est simplement bloqué.

## 4.4 Revenir en arrière

**Objectif** — Consulter l'historique, annuler la révision ratée, puis revenir à la révision 1.

**Commandes**

```bash
kubectl rollout history deployment/vitrine

# Retour à la révision précédente (1.28)
kubectl rollout undo deployment/vitrine
kubectl rollout status deployment/vitrine

# Retour à la révision 1 (1.27) et vérification de l'image
kubectl rollout undo deployment/vitrine --to-revision=1
kubectl get deploy vitrine -o jsonpath='{.spec.template.spec.containers[0].image}{"\n"}'
```

**Résultat attendu**

```text
REVISION  CHANGE-CAUSE
1         v1 : nginx 1.27
2         v2 : nginx 1.28
3         v3 : image erronée
deployment.apps/vitrine rolled back
nginx:1.27-alpine
```

> **Astuce** — En production, on ne modifie pas l'image en ligne de commande : on change le manifeste dans Git, et `kubectl apply` (ou un outil GitOps comme Argo CD) applique. L'historique de référence devient celui de Git.

## 4.5 Autres opérations

**Objectif** — Mettre à l'échelle, redémarrer, puis regrouper plusieurs modifications en un seul déploiement.

**Commandes**

```bash
# Mise à l'échelle : aucun nouveau ReplicaSet
kubectl scale deployment vitrine --replicas=6

# Recréer tous les Pods sans changer le modèle (ex. ConfigMap modifiée)
kubectl rollout restart deployment vitrine

# Regrouper plusieurs modifications… en un seul déploiement
kubectl rollout pause deployment vitrine
kubectl set image deployment/vitrine nginx=nginx:1.28-alpine
kubectl set resources deployment/vitrine -c nginx --requests=cpu=50m,memory=32Mi
kubectl rollout resume deployment vitrine
```

**À retenir** — `scale` ne crée pas de révision ; pendant une pause, les modifications s'accumulent et `resume` les déploie en une seule révision.

# 5. Exercice : l'application knote

## 5.1 Déployer knote et MongoDB

Déployez **knote**, une application de prise de notes en Node.js, avec sa base MongoDB.

| N° | Exigence |
|---|---|
| E1 | Deployment `mongo`, 1 réplica, label `app: mongo`, conteneur `mongo`, image `mongo:3.6.17-xenial`, port 27017 |
| E2 | Service ClusterIP `mongo`, port 27017 |
| E3 | Deployment `knote`, 2 réplicas, conteneur `app`, image `learnk8s/knote-js:1.0.0`, port 3000, `imagePullPolicy: Always` |
| E4 | Variable `MONGO_URL` = `mongodb://mongo:27017/dev` |
| E5 | Service NodePort `knote`, port 80 → 3000, nodePort 31300 |

**Commandes**

```bash
# Publier knote vers Windows, puis ouvrir http://192.168.56.10:8080 et créer une note
kubectl port-forward --address 0.0.0.0 svc/knote 8080:80 &
```

**Question**

1. Supprimez le Pod `mongo`. Vos notes ont-elles survécu ? Pourquoi ?

## 5.2 Sécuriser les mises à jour de knote

L'équipe veut que knote ne reçoive du trafic que lorsqu'il est vraiment prêt, et qu'une mise à jour ne fasse jamais baisser le nombre de Pods disponibles. Modifiez le Deployment knote (4 réplicas) :

| N° | Exigence |
|---|---|
| E6 | Stratégie `RollingUpdate` avec `maxSurge: 1` et `maxUnavailable: 0` |
| E7 | Sonde readiness HTTP sur `/`, port 3000, toutes les 2 secondes |
| E8 | Annotation `kubernetes.io/change-cause: "v2 : sonde readiness"` |

**Commandes**

```bash
# Terminal 2 (avant d'appliquer) : observer les Pods
kubectl get pods -l app=knote -w

# Terminal 1 : appliquer votre fichier, puis suivre le déploiement
kubectl apply -f <votre-fichier>.yaml
kubectl rollout status deployment/knote
```

# 6. Nettoyage

**Objectif** — Supprimer les ressources du lab et revenir au namespace `default`.

**Commandes**

```bash
kubectl delete namespace lab12
kubectl config set-context --current --namespace=default
```

# 7. Synthèse

| Commande | Effet |
|---|---|
| `kubectl set image` / `apply` | Nouvelle révision : nouveau ReplicaSet |
| `kubectl rollout status / history` | Suivre / lister les révisions |
| `kubectl rollout undo [--to-revision=N]` | Revenir à la révision précédente ou N |
| `kubectl rollout restart` | Recréer tous les Pods sans changer le modèle |
