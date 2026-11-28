config.vm.box = "bento/ubuntu-24.04"                    # image de base
config.vm.hostname = "k8s-lab"
config.vm.network "private_network", ip: "192.168.56.10" # joignable depuis Windows
config.vm.synced_folder "..", "/vagrant"                # le dépôt, vu depuis la VM
config.vm.provider "virtualbox" do |vb|
  vb.cpus   = 4
  vb.memory = 8192                                      # 3 nœuds Minikube × ~2 Go
end
config.vm.provision "shell", path: "provision-minikube.sh"
