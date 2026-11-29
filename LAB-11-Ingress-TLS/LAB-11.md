<h1 align="center">LAB 11 — Une entrée HTTP unique : Ingress et TLS</h1>

<p align="center"><em>Un NodePort par application ne tient pas à l'échelle. Installez un proxy HTTP unique à l'entrée du cluster, routez par nom d'hôte et par chemin, et passez en HTTPS.</em></p>

## Objectifs

À la fin de ce lab, vous saurez :

- installer un contrôleur Ingress et expliquer son rôle ;
- router le trafic HTTP par **nom d'hôte** et par **chemin** ;
- terminer le TLS sur l'Ingress avec un certificat stocké dans un Secret ;
- situer l'Ingress par rapport aux Services et à la Gateway API.

---

## 1. Mise en situation

Deux applications, `bleu` et `vert`, doivent être publiées sur le même port 80/443, sous les noms `bleu.lab.local` et `vert.lab.local`, puis sur un site unique `app.lab.local` avec deux chemins. L'accès doit finir en HTTPS.

---

## 2. Notions théoriques

### 2.1 Ingress et contrôleur Ingress

Publier chaque application en NodePort impose des ports exotiques et multiplie les points d'entrée. Un **Ingress** décrit des **règles HTTP** : « le nom `bleu.lab.local` va au Service `bleu` », « le chemin `/api` va au Service `api` ». Ces règles ne font rien seules : un **contrôleur Ingress**, un proxy HTTP qui tourne dans le cluster (Traefik, ingress-nginx, HAProxy…), les lit et route le trafic.

![Un contrôleur Ingress unique route les requêtes selon l'hôte et le chemin](img/lab11-fig1.svg)

| Objet | Rôle |
|---|---|
| Contrôleur (ici Traefik) | Le logiciel qui reçoit les requêtes et les route |
| `IngressClass` | Désigne quel contrôleur applique une règle |
| `Ingress` | Les règles hôte/chemin → Service, et le TLS |

### 2.2 La terminaison TLS

Le **TLS** chiffre le trafic et prouve l'identité du site grâce à un **certificat**. Avec un Ingress, c'est le contrôleur qui présente le certificat et **déchiffre** le trafic : on parle de terminaison TLS. Les Pods reçoivent ensuite du HTTP simple, sur le réseau interne du cluster.

![Le contrôleur présente le certificat rangé dans un Secret, puis transmet en HTTP](img/lab11-fig2.svg)

Le certificat et sa clé sont rangés dans un Secret de type `kubernetes.io/tls`, **dans le namespace de l'Ingress**. En production, **cert-manager** les obtient et les renouvelle automatiquement.

---

## 3. Énoncé

Sur le cluster, puis dans un namespace dédié `lab11` :

1. Installez le contrôleur Ingress Traefik.
2. Déployez deux applications, `bleu` et `vert`, chacune derrière un Service.
3. Publiez-les sous deux noms d'hôte, `bleu.lab.local` et `vert.lab.local`, avec un même Ingress.
4. Publiez-les sous un site unique `app.lab.local`, avec un chemin par application.
5. Passez en HTTPS le site `secure.lab.local` avec un certificat autosigné rangé dans un Secret.
6. Comparez l'Ingress et la Gateway API.

---

## 4. Réalisation pas à pas

### Étape 1 — Installer le contrôleur Traefik

Un objet **Ingress** n'est qu'une règle de routage ; il faut un **contrôleur** (Traefik, ingress-nginx, HAProxy…) qui la lise et route le trafic. Le dépôt fournit un manifeste Traefik exposé en NodePort.

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f /vagrant/addons/traefik.yaml
kubectl -n traefik rollout status deployment/traefik
kubectl -n traefik get pods,svc
kubectl get ingressclass
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME              TYPE       CLUSTER-IP     PORT(S)
service/traefik   NodePort   10.104.11.30   80:30080/TCP,443:30443/TCP,8080:30088/TCP
NAME      CONTROLLER                      PARAMETERS   AGE
traefik   traefik.io/ingress-controller   <none>       30s
```

### Étape 2 — Déployer deux applications

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl create namespace lab11
kubectl config set-context --current --namespace=lab11
mkdir -p ~/lab11 && cd ~/lab11
for c in bleu vert; do
  kubectl create deployment $c --image=traefik/whoami:v1.10.1 --replicas=2 -- /whoami --name=APPLICATION-${c^^}
  kubectl expose deployment $c --port=80
done
kubectl get deploy,svc
```

L'option `--name` fait afficher à chaque application son nom dans la réponse : vous saurez qui a répondu.

### Étape 3 — Routage par nom d'hôte

$\color{#8250df}{\textsf{Fichier}}$ [`ingress-hote.yaml`](manifestes/ingress-hote.yaml)

```yaml
apiVersion: networking.k8s.io/v1     # groupe d'API réseau
kind: Ingress                        # routage HTTP(S) vers des Services
metadata:
  name: par-hote
spec:
  ingressClassName: traefik          # quel contrôleur doit appliquer la règle
  rules:                             # liste des règles de routage
    - host: bleu.lab.local           # routage selon le nom d'hôte demandé (en-tête Host)
      http:                          # règles HTTP pour cet hôte
        paths:                       # liste des chemins
          - path: /                  # chemin de l'URL
            pathType: Prefix         # Prefix : ce chemin et ses sous-chemins (Exact : strict)
            backend:                 # destination de la requête
              service: { name: bleu, port: { number: 80 } }   # Service et port visés
    - host: vert.lab.local
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service: { name: vert, port: { number: 80 } }
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f ingress-hote.yaml
kubectl get ingress
curl -s -H "Host: bleu.lab.local" http://192.168.49.2:30080 | grep Name
curl -s -H "Host: vert.lab.local" http://192.168.49.2:30080 | grep Name
curl -s -o /dev/null -w "%{http_code}\n" -H "Host: autre.lab.local" http://192.168.49.2:30080
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME       CLASS     HOSTS                           ADDRESS   PORTS   AGE
par-hote   traefik   bleu.lab.local,vert.lab.local             80      5s
Name: APPLICATION-BLEU
Name: APPLICATION-VERT
404
```

Pour tester depuis le navigateur Windows, relayez Traefik vers la VM, puis ajoutez les noms dans `C:\Windows\System32\drivers\etc\hosts` (Bloc-notes **en administrateur**) :

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl -n traefik port-forward --address 0.0.0.0 svc/traefik 8080:80 8443:443 > /dev/null &
```

$\color{#8250df}{\textsf{Fichier}}$ [`hosts-windows.txt`](manifestes/hosts-windows.txt)

```text
192.168.56.10  bleu.lab.local vert.lab.local app.lab.local secure.lab.local
```

Puis ouvrez `http://bleu.lab.local:8080` et `http://vert.lab.local:8080`.

> **Info** — Le client envoie le nom demandé dans l'en-tête HTTP `Host`. C'est ce qui permet à un seul proxy, sur une seule IP, de servir des dizaines de sites.

### Étape 4 — Routage par chemin

$\color{#8250df}{\textsf{Fichier}}$ [`ingress-chemin.yaml`](manifestes/ingress-chemin.yaml)

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: par-chemin
spec:
  ingressClassName: traefik
  rules:
    - host: app.lab.local
      http:
        paths:
          - path: /bleu
            pathType: Prefix
            backend:
              service: { name: bleu, port: { number: 80 } }
          - path: /vert
            pathType: Prefix
            backend:
              service: { name: vert, port: { number: 80 } }
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f ingress-chemin.yaml
curl -s -H "Host: app.lab.local" http://192.168.49.2:30080/bleu | grep -E "Name|GET"
curl -s -H "Host: app.lab.local" http://192.168.49.2:30080/vert/api | grep -E "Name|GET"
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
Name: APPLICATION-BLEU
GET /bleu HTTP/1.1
Name: APPLICATION-VERT
GET /vert/api HTTP/1.1
```

> **Attention** — Le chemin est transmis **tel quel** à l'application (`/bleu`). Si elle n'attend que `/`, il faut une réécriture, propre à chaque contrôleur (un Middleware `stripPrefix` chez Traefik, une annotation chez ingress-nginx). Ce n'est pas portable.

### Étape 5 — HTTPS avec un certificat

Générez un certificat autosigné pour `secure.lab.local` et rangez-le dans un Secret de type `kubernetes.io/tls` :

$\color{#0969da}{\textsf{Commandes}}$

```bash
openssl req -x509 -nodes -newkey rsa:2048 -days 365 \
  -keyout tls.key -out tls.crt \
  -subj "/CN=secure.lab.local" -addext "subjectAltName=DNS:secure.lab.local"
kubectl create secret tls secure-tls --cert=tls.crt --key=tls.key
```

$\color{#8250df}{\textsf{Fichier}}$ [`ingress-tls.yaml`](manifestes/ingress-tls.yaml)

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: securise
spec:
  ingressClassName: traefik
  tls:                               # HTTPS terminé par le contrôleur Ingress
    - hosts: [secure.lab.local]      # hôtes couverts par le certificat
      secretName: secure-tls         # Secret de type TLS : certificat présenté aux clients
  rules:
    - host: secure.lab.local
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service: { name: vert, port: { number: 80 } }
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f ingress-tls.yaml
R="--resolve secure.lab.local:30443:192.168.49.2"
curl -sk $R https://secure.lab.local:30443 | grep Name
echo | openssl s_client -connect 192.168.49.2:30443 -servername secure.lab.local 2>/dev/null | openssl x509 -noout -subject -enddate
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
Name: APPLICATION-VERT
subject=CN=secure.lab.local
notAfter=Nov 27 10:15:02 2027 GMT
```

`-k` accepte le certificat autosigné. En production, **cert-manager** obtient et renouvelle automatiquement des certificats Let's Encrypt ou d'une PKI d'entreprise.

### Étape 6 — Ingress ou Gateway API ?

|  | Ingress | Gateway API |
|---|---|---|
| Statut | Stable, figé : plus d'évolution | Successeur officiel, en adoption |
| Protocoles | HTTP(S) | HTTP, gRPC, TCP, UDP, TLS |
| Rôles | Un seul objet | `GatewayClass` (fournisseur), `Gateway` (exploitant), `HTTPRoute` (développeur) |
| Réécriture, poids, en-têtes | Annotations propres au contrôleur | Champs standards |

Traefik, comme la plupart des contrôleurs, implémente les deux. Les règles de ce lab s'écriraient avec une `Gateway` et deux `HTTPRoute`.

---

## 5. Exercice

1. Ajoutez un hôte `www.lab.local` qui envoie `/` vers `vert` et `/admin` vers `bleu`, en HTTPS avec un nouveau certificat.
2. Que renvoie Traefik pour `https://www.lab.local:30443/inexistant` ? Pourquoi ?
3. Pourquoi l'Ingress gagne-t-il à être placé derrière un vrai équilibreur (ou un Service LoadBalancer) en production ?

---

## 6. Nettoyage

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl delete namespace lab11
kubectl config set-context --current --namespace=default
```

Conservez Traefik : il servira au projet final (LAB 18). Retirez les lignes ajoutées au fichier `hosts` de Windows si vous le souhaitez.

---

## À retenir

| Objet | Rôle |
|---|---|
| Contrôleur Ingress | Le proxy HTTP qui fait le travail (Traefik ici) |
| `IngressClass` | Désigne le contrôleur qui applique une règle |
| `Ingress` | Règles hôte/chemin → Service, terminaison TLS |
| Secret `kubernetes.io/tls` | Certificat et clé présentés aux clients |
