<h1 align="center">LAB 01 — Découvrir l'environnement du laboratoire</h1>

<p align="center"><em>Construire la machine virtuelle qui hébergera le cluster Minikube, comprendre les couches de virtualisation et vérifier que tout est prêt pour Kubernetes.</em></p>

## Objectifs

À la fin de ce lab, vous saurez :

- expliquer la différence entre une machine virtuelle et un conteneur ;
- décrire les couches du laboratoire : Windows, VM, Docker, nœuds Minikube, Pods ;
- créer, démarrer, sauvegarder et arrêter la VM avec Vagrant ;
- vérifier que Docker, kubectl et Minikube sont opérationnels.

---

## 1. Mise en situation

Votre équipe va exploiter Kubernetes en production. Pour apprendre sans risque, chacun dispose d'un laboratoire identique : **une VM Ubuntu** qui héberge un **cluster Minikube de trois nœuds**. La VM est décrite dans un fichier, le `Vagrantfile`, pour que tout le monde reconstruise exactement le même environnement en une commande.

---

## 2. Notions théoriques

### 2.1 Machine virtuelle et conteneur

Une **machine virtuelle** (VM) simule un ordinateur complet : processeur, mémoire, disque et surtout **son propre noyau** de système d'exploitation. Elle démarre en une minute et pèse plusieurs gigaoctets. Un **conteneur**, lui, n'est qu'un processus isolé qui **partage le noyau** de la machine hôte : il démarre en une seconde et ne contient que l'application et ses bibliothèques.

|  | Machine virtuelle | Conteneur |
|---|---|---|
| Isole | Un système complet, noyau compris | Un processus et ses fichiers |
| Démarrage | Dizaines de secondes | Moins d'une seconde |
| Taille | Gigaoctets | Mégaoctets |
| Outil ici | VirtualBox, piloté par Vagrant | Docker, puis containerd dans Kubernetes |

Kubernetes ne crée pas de VM : il **orchestre des conteneurs** répartis sur plusieurs machines, les **nœuds**.

### 2.2 Les couches du laboratoire

Le laboratoire empile quatre niveaux. Sur Windows, VirtualBox exécute la VM `k8s-lab`. Dans cette VM, Docker exécute trois conteneurs qui jouent chacun le rôle d'un **nœud** Kubernetes. Dans chaque nœud, Kubernetes exécute vos **Pods**.

![Les couches du laboratoire, de Windows jusqu'aux Pods](img/lab01-fig1.svg)

Avec Minikube, un « nœud » n'est donc pas une machine physique mais un conteneur Docker : c'est ce qui permet d'avoir un cluster de trois nœuds sur un seul poste. Les commandes Kubernetes que vous apprendrez sont **exactement les mêmes** que sur un cluster de production.

### 2.3 Le réseau du laboratoire

La VM possède deux cartes réseau : une carte **NAT** pour accéder à Internet (téléchargement des images) et une carte **host-only** `192.168.56.10`, joignable depuis Windows. Les trois nœuds Minikube vivent sur un réseau Docker interne, `192.168.49.0/24`, **joignable depuis la VM seulement**.

![Accès depuis Windows : un tunnel kubectl port-forward relaie le trafic vers le cluster](img/lab01-fig2.svg)

Conséquence pratique : pour ouvrir une application dans le navigateur Windows, on lance dans la VM `kubectl port-forward --address 0.0.0.0 …` puis on ouvre `http://192.168.56.10:<port>`. Ce geste reviendra dans de nombreux labs.

### 2.4 L'infrastructure décrite par du code

Le `Vagrantfile` **décrit** la VM au lieu de la construire à la main : image de base, nom, adresse IP, processeurs, mémoire, script d'installation. C'est le principe de l'Infrastructure as Code, que Kubernetes généralise avec ses manifestes YAML : on écrit l'**état voulu**, un outil se charge de l'atteindre.

---

## 3. Énoncé

Sur votre poste Windows :

1. Vérifiez que Vagrant et VirtualBox sont installés, puis récupérez le dépôt de la formation.
2. Lisez le `Vagrantfile` et repérez les caractéristiques de la VM : image, adresse IP, processeurs, mémoire.
3. Créez la VM `k8s-lab` avec Vagrant.
4. Connectez-vous à la VM et vérifiez que Docker, kubectl et Minikube fonctionnent.
5. Prenez un instantané de la VM, puis arrêtez-la proprement.

---

## 4. Réalisation pas à pas

### Étape 1 — Vérifier le poste et récupérer le dépôt

Ouvrez **PowerShell** (pas en administrateur) :

$\color{#0969da}{\textsf{Commandes PowerShell · Windows}}$

```powershell
vagrant --version                     # Vagrant 2.4.x
VBoxManage --version                  # 7.x
git clone https://github.com/hajjiBel/k8s.git
cd k8s\minikube
Get-ChildItem                         # Vagrantfile, provision-minikube.sh
```

> **Attention** — Si la création de la VM échoue avec `VT-x is not available`, la virtualisation est désactivée dans le BIOS, ou Hyper-V la monopolise : `bcdedit /set hypervisorlaunchtype off` puis redémarrage.

### Étape 2 — Lire le Vagrantfile

$\color{#8250df}{\textsf{Fichier}}$ [`Vagrantfile-extrait.rb`](manifestes/Vagrantfile-extrait.rb)

```ruby
config.vm.box = "bento/ubuntu-24.04"                    # image de base
config.vm.hostname = "k8s-lab"
config.vm.network "private_network", ip: "192.168.56.10" # joignable depuis Windows
config.vm.synced_folder "..", "/vagrant"                # le dépôt, vu depuis la VM
config.vm.provider "virtualbox" do |vb|
  vb.cpus   = 4
  vb.memory = 8192                                      # 3 nœuds Minikube × ~2 Go
end
config.vm.provision "shell", path: "provision-minikube.sh"
```

Le script `provision-minikube.sh` installe **Docker**, **kubectl**, **Minikube** et **Helm**, et prépare l'alias `k` et la complétion. Il ne démarre pas le cluster : ce sera l'objet du LAB 02.

### Étape 3 — Créer la VM

$\color{#0969da}{\textsf{Commandes PowerShell · Windows}}$

```powershell
vagrant up                            # crée la VM et exécute le script d'installation
vagrant status
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
==> default: Provisionnement terminé : docker 28.x · kubectl v1.36.x · v1.37.x
Current machine states:
default                   running (virtualbox)
```

> **Astuce** — Sur un poste de 8 Go de RAM, réduisez la VM **avant** `vagrant up` : `$env:K8S_MEMORY = "6144"`. Le premier téléchargement de la box prend 5 à 10 minutes ; il n'a lieu qu'une fois.

### Étape 4 — Explorer la VM

$\color{#0969da}{\textsf{Commandes PowerShell · Windows}}$

```powershell
vagrant ssh
```

$\color{#0969da}{\textsf{Commandes}}$

```bash
hostname; lsb_release -ds             # k8s-lab, Ubuntu 24.04
nproc; free -h                        # 4 vCPU, ~8 Go
ip -4 -brief addr                     # eth0 = NAT, eth1 = 192.168.56.10
docker run --rm hello-world | head -3 # Docker fonctionne, sans sudo
kubectl version --client
minikube version
ls /vagrant                           # le dépôt : addons, manifests, minikube
```

$\color{#1a7f37}{\textsf{Résultat attendu}}$

```text
k8s-lab
Ubuntu 24.04.3 LTS
eth1   UP   192.168.56.10/24
Hello from Docker!
Client Version: v1.36.x
minikube version: v1.37.x
addons  manifests  minikube  README.md
```

> **Info** — Si `docker run` répond `permission denied`, fermez la session (`exit`) et reconnectez-vous : l'ajout de l'utilisateur `vagrant` au groupe `docker` n'est pris en compte qu'à la connexion suivante.

### Étape 5 — Sauvegarder et arrêter la VM

Quittez la VM :

$\color{#0969da}{\textsf{Commandes}}$

```bash
exit
```

$\color{#0969da}{\textsf{Commandes PowerShell · Windows}}$

```powershell
vagrant snapshot save vierge          # instantané avant le LAB 02
vagrant halt                          # arrêt propre (le disque est conservé)
vagrant up                            # redémarrage (sans réinstaller)
```

---

## 5. Exercice : prérequis du cluster

Dans la VM, relevez les valeurs suivantes. Elles serviront au LAB 02.

| N° | Question | Commande indicative |
|---|---|---|
| E1 | Combien de vCPU et de mémoire libre ? | `nproc`, `free -h` |
| E2 | Quel espace disque reste-t-il ? | `df -h /` |
| E3 | Quelle version de Docker, et quel pilote de stockage ? | `docker info \| grep -E 'Server Version\|Storage Driver'` |
| E4 | La VM accède-t-elle aux registres d'images ? | `docker pull busybox:1.36` |
| E5 | Depuis Windows, la VM répond-elle ? | `ping 192.168.56.10` (PowerShell) |

### Questions

1. Pourquoi Minikube a-t-il besoin d'environ 2 Go de mémoire **par nœud** ?
2. Pourquoi les nœuds `192.168.49.x` ne sont-ils pas joignables directement depuis Windows ?

---

## À retenir

| Commande | Effet |
|---|---|
| `vagrant up` / `vagrant halt` | Démarrer / arrêter la VM |
| `vagrant ssh` | Session SSH dans la VM |
| `vagrant snapshot save / restore <nom>` | Sauvegarder / revenir à un état |
| `kubectl port-forward --address 0.0.0.0 …` | Ouvrir une application du cluster depuis Windows |
