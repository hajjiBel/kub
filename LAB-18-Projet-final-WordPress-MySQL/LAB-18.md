<h1 align="center">LAB 18 — Projet final : un blog WordPress et MySQL</h1>

<p align="center"><em>Pas de pas-à-pas, un besoin, un cahier des charges et une recette. Vous êtes l'équipe plateforme ; l'équipe éditoriale attend son blog.</em></p>

---

# Objectifs pédagogiques

Mobiliser en autonomie l'ensemble de la formation : namespaces, Secrets et ConfigMaps, stockage persistant, Deployments et StatefulSets, sondes, Services, Ingress, ressources et NetworkPolicies.

# 1. Mise en situation

L'équipe éditoriale veut un blog **WordPress** accessible à l'adresse `blog.lab.local`. Les articles et les images doivent survivre à toute panne de Pod. La base de données ne doit être joignable que par WordPress. Vous livrez un dossier de manifestes rejouable sur n'importe quel cluster.

- **Organisation** : travail en binôme.
- **Livrable** : le dossier `~/mon-blog/` avec un fichier par objet ou par composant, appliqué par `kubectl apply -f ~/mon-blog/`.

# 2. Notions théoriques

## 2.1 Assembler les briques

Ce projet réunit les objets des trois jours. Chacun répond à une question précise ; avant d'écrire un manifeste, identifiez la question à laquelle il répond.

![Architecture cible du blog dans le namespace blog](img/lab18-fig1.svg)

| Question | Objet | Lab |
|---|---|---|
| Où ranger l'application ? | Namespace | 04 |
| Comment fournir mots de passe et paramètres ? | Secret, ConfigMap | 09 |
| Comment garder les données ? | PVC, StorageClass, StatefulSet | 13, 14 |
| Comment déployer et mettre à jour ? | Deployment | 12 |
| Comment savoir si c'est prêt ? | Sondes, initContainer | 06 |
| Comment joindre l'application ? | Service, Ingress | 10, 11 |
| Comment protéger la base ? | NetworkPolicy, ressources | 15, 16 |

# 3. Énoncé

Déployez le blog dans le namespace `blog` en respectant le cahier des charges suivant.

| N° | Exigence |
|---|---|
| **Organisation** | |
| C1 | Tout est dans le namespace `blog`, défini par un manifeste |
| **Configuration** | |
| C2 | Un Secret `blog-secrets` contient le mot de passe root MySQL et celui de l'utilisateur `wp` |
| C3 | Une ConfigMap `blog-config` contient le nom de la base (`wordpress`), l'utilisateur (`wp`) et l'hôte (`mysql`) |
| **Base de données** | |
| C4 | MySQL `mysql:8.4` en StatefulSet à 1 réplica, avec un volume de 2 Gi par `volumeClaimTemplates` |
| C5 | Un Service headless `mysql` sur le port 3306 |
| C6 | Sonde readiness `exec` : `mysqladmin ping -h 127.0.0.1` |
| C7 | Ressources : requests 250m / 512Mi, limit mémoire 1Gi |
| **Application** | |
| C8 | WordPress `wordpress:6-apache` en Deployment, stratégie `Recreate`, avec un PVC de 1 Gi monté sur `/var/www/html` |
| C9 | Variables `WORDPRESS_DB_HOST`, `WORDPRESS_DB_NAME`, `WORDPRESS_DB_USER`, `WORDPRESS_DB_PASSWORD` tirées de C2 et C3 |
| C10 | Sondes startup et readiness `httpGet` sur `/wp-login.php`, port 80 |
| C11 | Un initContainer attend que `mysql` réponde sur le port 3306 avant de démarrer WordPress |
| **Exposition et sécurité** | |
| C12 | Service ClusterIP `wordpress`, Ingress `blog.lab.local` avec `ingressClassName: traefik` |
| C13 | NetworkPolicy : seuls les Pods `app=wordpress` peuvent joindre MySQL sur le port 3306 |

> **Astuce** — Validez chaque fichier avant de l'appliquer : `kubectl apply -f fichier.yaml --dry-run=server`. Reprenez les manifestes des labs précédents plutôt que de partir de zéro.

# 4. Réalisation

## 4.1 Vérifier les prérequis

**Objectif** — S'assurer que Traefik (LAB 11) et la StorageClass `local-path` par défaut (LAB 13) sont installés, puis préparer le dossier du livrable.

**Commandes**

```bash
kubectl -n traefik get deploy traefik
kubectl get storageclass
mkdir -p ~/mon-blog && cd ~/mon-blog
```

**Résultat attendu** — Le Deployment `traefik` est disponible et `local-path` apparaît comme classe `(default)`.

## 4.2 Écrire et tester les manifestes

**Objectif** — Construire le livrable dans l'ordre conseillé, avec un **test après chaque étape**.

| Étape | Fichiers | Test de validation |
|---|---|---|
| 1 | `00-namespace.yaml`, `01-config.yaml` | `kubectl get secret,cm -n blog` |
| 2 | `10-mysql.yaml` | `kubectl -n blog exec mysql-0 -- mysqladmin ping -h 127.0.0.1 -uroot -p…` |
| 3 | Test de la base | Depuis un Pod `mysql:8.4` : connexion avec l'utilisateur `wp` |
| 4 | `20-wordpress.yaml` | Pod `1/1`, `kubectl -n blog logs deploy/wordpress` sans erreur |
| 5 | `30-ingress.yaml` | `curl -sI -H "Host: blog.lab.local" http://192.168.49.2:30080` → `302` vers l'installation |
| 6 | Installation | Relais Traefik du LAB 11 actif, `blog.lab.local` ajouté au fichier `hosts` de Windows, puis navigateur : `http://blog.lab.local:8080`, création du site et d'un article |
| 7 | `40-netpol.yaml` | Un Pod sans le label `app=wordpress` ne joint plus `mysql:3306` |

**Commandes** — Tester la connexion réseau à MySQL sans client :

```bash
kubectl -n blog run t --image=busybox:1.36 --rm -it --restart=Never -- nc -zv -w 2 mysql 3306
```

**À retenir** — Ne passez à l'étape suivante qu'une fois le test de l'étape en cours validé.

## 4.3 Recette

**Objectif** — Le formateur, ou un autre binôme, déroule la recette sur **votre** cluster.

| N° | Test | Résultat attendu |
|---|---|---|
| R1 | `kubectl delete namespace blog`, puis `kubectl apply -f ~/mon-blog/` | Tout se recrée sans intervention manuelle |
| R2 | `kubectl -n blog delete pod -l app=wordpress` | Le blog revient, articles et images intacts |
| R3 | `kubectl -n blog delete pod mysql-0` | Le blog revient, articles intacts |
| R4 | Test `nc` depuis un Pod quelconque vers `mysql:3306` | Refusé (timeout) |
| R5 | `kubectl -n blog get secret blog-secrets -o yaml` | Les mots de passe n'apparaissent dans aucun autre manifeste |
| R6 | `kubectl -n blog describe pod -l app=wordpress` | Requests, sondes et initContainer présents |

> **Attention** — R1 détruit les PVC du namespace : les articles sont perdus, c'est attendu. Faites R2 et R3 **avant** R1 si vous voulez garder votre article de test.
