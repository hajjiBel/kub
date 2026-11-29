<h1 align="center">LAB 10 — Exposer les applications : les Services</h1>

<p align="center"><em>Les Pods naissent et meurent, leurs adresses changent. Un Service fournit une adresse et un nom stables devant un groupe de Pods.</em></p>

## Objectifs

À la fin de ce lab, vous saurez :

- exposer un groupe de Pods à l'intérieur du cluster (ClusterIP) ;
- lire les EndpointSlices d'un Service et comprendre le rôle du selector ;
- joindre un Service par son nom DNS, depuis le même namespace ou un autre ;
- exposer une application à l'extérieur (NodePort) ;
- expliquer ce qu'apporte, et ce que demande, un Service LoadBalancer.

---

## 1. Mise en situation

L'application `whoami` tourne en trois exemplaires. Le front-end doit la joindre par un **nom fixe**, et l'équipe de test doit y accéder depuis son poste Windows.

---

## 2. Notions théoriques

### 2.1 Le Service : une adresse stable devant des Pods éphémères

Les Pods sont recréés en permanence et changent d'IP. Un **Service** fournit devant eux une **adresse IP virtuelle fixe** (la ClusterIP) et un **nom DNS**. Il trouve ses Pods par un **selector** et répartit les connexions entre eux.

![Le trajet d'une requête vers un Service ClusterIP](img/lab10-fig1.svg)

| Pièce | Rôle |
|---|---|
| `selector` | Désigne les Pods visés par leurs labels |
| ClusterIP | Adresse virtuelle : aucune interface ne la porte |
| EndpointSlice | Liste à jour des IP des Pods prêts |
| kube-proxy | Traduit, sur chaque nœud, la ClusterIP vers l'IP d'un Pod |
| CoreDNS | Résout le nom du Service en ClusterIP |

### 2.2 Les types de Service

Le type d'un Service fixe **d'où** on peut le joindre. Chaque type ajoute une couche au précédent : un NodePort possède aussi une ClusterIP, un LoadBalancer possède aussi un NodePort.

![ClusterIP, NodePort et LoadBalancer : trois portées d'exposition](img/lab10-fig2.svg)

En production, on expose rarement chaque application en NodePort : on place un **Ingress** (LAB 11) derrière un seul LoadBalancer.

---

## 3. Énoncé

Dans un namespace dédié `lab10` :

1. Déployez l'application `whoami` en trois exemplaires et un Pod de test `debug`.
2. Exposez `whoami` dans le cluster avec un Service ClusterIP et vérifiez que les requêtes sont réparties entre les Pods.
3. Observez les EndpointSlices du Service pendant une mise à l'échelle.
4. Joignez le Service par son nom DNS, depuis le même namespace puis depuis un autre.
5. Exposez l'application à l'extérieur du cluster avec un Service NodePort et ouvrez-la depuis Windows.
6. Créez un Service LoadBalancer et expliquez son état `<pending>`.

---

## 4. Réalisation pas à pas

### Étape 1 — Déployer l'application

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl create namespace lab10
kubectl config set-context --current --namespace=lab10
mkdir -p ~/lab10 && cd ~/lab10
kubectl create deployment whoami --image=traefik/whoami:v1.10.1 --replicas=3
kubectl get pods -l app=whoami -o wide
kubectl run debug --image=busybox:1.36 -- sleep 7200
```

Notez les trois IP : elles changeront à chaque recréation de Pod. Personne ne doit les utiliser directement.

### Étape 2 — Service ClusterIP
Un ClusterIP est le type de Service Kubernetes qui permet d'exposer une application uniquement à l'intérieur du cluster.
Il permet aux Pods de communiquer entre eux sans connaître directement les adresses IP des autres Pods.

$\color{#8250df}{\textsf{Fichier}}$ [`svc-clusterip.yaml`](manifestes/svc-clusterip.yaml)

```yaml
apiVersion: v1
kind: Service
metadata:
  name: whoami
spec:
  type: ClusterIP              # type par défaut : accessible dans le cluster uniquement
  selector:
    app: whoami                # les Pods ciblés
  ports:
    - port: 80                 # port du Service
      targetPort: 80           # port des conteneurs
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f svc-clusterip.yaml
kubectl get svc whoami
kubectl exec debug -- sh -c 'for i in 1 2 3 4 5 6; do wget -qO- http://whoami | grep Hostname; done'
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME     TYPE        CLUSTER-IP     EXTERNAL-IP   PORT(S)   AGE
whoami   ClusterIP   10.96.142.17   <none>        80/TCP    4s
Hostname: whoami-5d8c7b9f6c-7kq2x
Hostname: whoami-5d8c7b9f6c-p9m4z
Hostname: whoami-5d8c7b9f6c-7kq2x
Hostname: whoami-5d8c7b9f6c-x2vbn
...
```

Les requêtes sont **réparties** entre les trois Pods. La ClusterIP est virtuelle : aucune interface ne la porte ; `kube-proxy` programme sur chaque nœud des règles qui la traduisent vers l'IP d'un Pod.

### Étape 3 — EndpointSlices : le lien Service → Pods
Un EndpointSlice est une ressource Kubernetes qui contient la liste des points d'accès (endpoints) associés à un Service.
Dans notre exemple, il contient les adresses IP des Pods qui correspondent au Service whoami.

On peut simplifier son rôle ainsi :
Service whoami ---> EndpointSlice -----> [10.244.194.70, 10.244.126.44, 10.244.194.71]

Autrement dit :
- Le Service fournit un point d'accès stable.
- L'EndpointSlice répertorie les adresses IP des Pods associés.
- Kubernetes actualise cette liste lorsque les Pods changent.
  
$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl get endpointslices -l kubernetes.io/service-name=whoami
kubectl scale deployment whoami --replicas=5
kubectl get endpointslices -l kubernetes.io/service-name=whoami
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME           ADDRESSTYPE   PORTS   ENDPOINTS                                      AGE
whoami-x7f2k   IPv4          80      10.244.194.70,10.244.126.12,10.244.194.71     1m
NAME           ADDRESSTYPE   PORTS   ENDPOINTS                                      AGE
whoami-x7f2k   IPv4          80      10.244.194.70,10.244.126.12 + 3 more...       1m
```

La liste suit les Pods **en temps réel** : elle est calculée à partir du selector, et seuls les Pods **prêts** (readiness, LAB 06) y sont marqués `ready`.

> **Attention** — Un selector qui ne correspond à aucun Pod donne un Service **sans endpoints** : il existe, a une IP, mais les connexions échouent. Premier réflexe en cas de panne : `kubectl get endpointslices -l kubernetes.io/service-name=<svc>`.

### Étape 4 — Le DNS interne
Dans Kubernetes, CoreDNS permet aux applications de communiquer entre elles en utilisant des noms DNS plutôt que des adresses IP.
Lorsqu'un Service est créé, Kubernetes lui associe automatiquement un nom DNS.
Par exemple, pour un Service nommé whoami dans le namespace lab10, son nom DNS complet est :
whoami.lab10.svc.cluster.local

CoreDNS crée un nom pour chaque Service : `<service>.<namespace>.svc.cluster.local`.

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl exec debug -- nslookup whoami
kubectl exec debug -- cat /etc/resolv.conf
kubectl run autre -n default --image=busybox:1.36 --rm -it --restart=Never -- \
  wget -qO- -T 3 http://whoami.lab10 | grep Hostname
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
Name:   whoami.lab10.svc.cluster.local
Address: 10.96.142.17
search lab10.svc.cluster.local svc.cluster.local cluster.local
nameserver 10.96.0.10
Hostname: whoami-5d8c7b9f6c-x2vbn
```

| Depuis | Nom à utiliser |
|---|---|
| Le même namespace | `whoami` |
| Un autre namespace | `whoami.lab10` |
| Forme complète | `whoami.lab10.svc.cluster.local` |

### Étape 5 — Service NodePort

Un NodePort ouvre le **même port** (30000-32767) sur **tous** les nœuds et le redirige vers le Service.

$\color{#8250df}{\textsf{Fichier}}$ [`svc-nodeport.yaml`](manifestes/svc-nodeport.yaml)

```yaml
apiVersion: v1
kind: Service
metadata:
  name: whoami-np
spec:
  type: NodePort
  selector:
    app: whoami
  ports:
    - port: 80
      targetPort: 80
      nodePort: 31008          # facultatif : choisi au hasard s'il est omis
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl apply -f svc-nodeport.yaml
kubectl get svc whoami-np
for ip in 192.168.49.2 192.168.49.3 192.168.49.4; do curl -s http://$ip:31008 | grep Hostname; done
kubectl port-forward --address 0.0.0.0 svc/whoami-np 8080:80 &      # relais vers Windows
```

Depuis Windows, ouvrez `http://192.168.56.10:8080` puis rechargez la page : le `Hostname` change. Arrêtez le relais avec `kill %1`.

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME        TYPE       CLUSTER-IP      EXTERNAL-IP   PORT(S)        AGE
whoami-np   NodePort   10.110.31.200   <none>        80:31008/TCP   3s
Hostname: whoami-5d8c7b9f6c-p9m4z
```

### Étape 6 — Service LoadBalancer

Un Service LoadBalancer est un NodePort pour lequel Kubernetes demande à l'infrastructure de créer un équilibreur de charge externe. Cet équilibreur reçoit une adresse publique (ou une IP du réseau local), affichée dans la colonne EXTERNAL-IP, et répartit le trafic vers les nœuds du cluster. C'est le contrôleur du fournisseur (cloud-controller-manager chez AWS, Azure ou GCP, ou MetalLB sur site) qui fait ce travail.

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl expose deployment whoami --name=whoami-lb --type=LoadBalancer --port=80
kubectl get svc whoami-lb
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
NAME        TYPE           CLUSTER-IP     EXTERNAL-IP   PORT(S)        AGE
whoami-lb   LoadBalancer   10.98.20.114   <pending>     80:30412/TCP   5s
```

> **Astuce** — Avec Minikube, `minikube tunnel` (dans un second terminal, laissé ouvert) joue le rôle du fournisseur : il attribue une EXTERNAL-IP aux Services LoadBalancer, joignable depuis la VM.

`<pending>` est **normal** sur notre cluster : un LoadBalancer demande à un fournisseur (AWS, Azure, GCP… ou MetalLB sur site) de créer un équilibreur externe. Sans fournisseur, il se comporte comme un NodePort (`30412` ici).

| Type | Accessible depuis | Usage |
|---|---|---|
| ClusterIP | Le cluster | Communication entre applications |
| NodePort | IP des nœuds : 30000-32767 | Tests, labos, derrière un équilibreur externe |
| LoadBalancer | IP publique du fournisseur | Production sur cloud |
| (Ingress, LAB 11) | Un point d'entrée HTTP pour N applications | Sites et API Web |

---

## 5. Exercice : un Service en panne

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl create deployment web --image=nginx:1.28-alpine --replicas=2
kubectl apply -f /vagrant/manifests/lab10/svc-web-panne.yaml
kubectl exec debug -- wget -qO- -T 3 http://web
```

La requête échoue. Le manifeste du Service contient **deux** erreurs. Trouvez-les sans l'ouvrir, avec `kubectl describe svc web`, les EndpointSlices et `kubectl get pods --show-labels`, puis corrigez le Service et prouvez qu'il répond.

---

## 6. Nettoyage

$\color{#0969da}{\textsf{Commandes}}$

```bash
kubectl delete namespace lab10
kubectl config set-context --current --namespace=default
```

---

## À retenir

| Notion | En une phrase |
|---|---|
| selector | Désigne les Pods du Service |
| EndpointSlice | Liste à jour des IP des Pods prêts |
| `port` / `targetPort` / `nodePort` | Port du Service / du conteneur / du nœud |
| DNS | `<svc>.<namespace>.svc.cluster.local` |
