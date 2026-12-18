# Create a Linux VM

Goal: go beyond a single resource group — build a full (minimal) network stack and a Linux VM: virtual network, subnet, public IP, network security group, network interface, a storage account for boot diagnostics, an SSH key pair, and the VM itself.

Prerequisite: Terraform and the Azure CLI already installed, and `az login` already authenticated.

---

## The files

**`providers.tf`** — same role as before (declare + configure provider plugins), but this config needs a third plugin: `azapi`. The `azurerm` provider doesn't generate SSH keys itself, so this tutorial reaches for `azapi` — a lower-level provider that can call *any* Azure Resource Manager API directly, including ones `azurerm` hasn't wrapped yet.
```hcl
terraform {
  required_version = ">=0.12"

  required_providers {
    azapi = {
      source  = "azure/azapi"
      version = "~>1.5"
    }
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~>3.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~>3.0"
    }
  }
}

provider "azurerm" {
  features {}
}
```

**`ssh.tf`** — generates an SSH key pair *in Azure* (not on your laptop) via the `azapi` provider, so the VM has something to authenticate with.
```hcl
resource "random_pet" "ssh_key_name" {
  prefix    = "ssh"
  separator = ""
}

resource "azapi_resource_action" "ssh_public_key_gen" {
  type        = "Microsoft.Compute/sshPublicKeys@2022-11-01"
  resource_id = azapi_resource.ssh_public_key.id
  action      = "generateKeyPair"
  method      = "POST"

  response_export_values = ["publicKey", "privateKey"]
}

resource "azapi_resource" "ssh_public_key" {
  type      = "Microsoft.Compute/sshPublicKeys@2022-11-01"
  name      = random_pet.ssh_key_name.id
  location  = azurerm_resource_group.rg.location
  parent_id = azurerm_resource_group.rg.id
}

output "key_data" {
  value = azapi_resource_action.ssh_public_key_gen.output.publicKey
}

output "ssh_private_key" {
  value     = azapi_resource_action.ssh_public_key_gen.output.privateKey
  sensitive = true
}
```
`azapi_resource` declares the SSH key *object* in Azure; `azapi_resource_action` calls its `generateKeyPair` action (an Azure API operation, not a plain "create") to actually produce the key material.

SSH keys come in a pair, and the two outputs above expose each half:
- **`key_data`** — the *public* key. This gets installed on the VM (via `admin_ssh_key.public_key` in `main.tf`, below) and isn't secret — anyone can see it.
- **`ssh_private_key`** — the *private* key. This is the half **you** need locally to actually authenticate — SSH can't log in with the public key alone, since the whole point of the key pair is that only the private key can prove you're the party the public key trusts. Marked `sensitive` so plain `terraform output` won't print it by accident; you retrieve it deliberately with `-raw` (see SSH section, below).

**`main.tf`** — the resource stack itself, in the order a VM actually needs these pieces to exist:
- `azurerm_resource_group.rg` — fixed name `RG1`, the container everything else lives in.
- `azurerm_virtual_network` — the private network address space (`172.16.0.0/16`) the VM's NIC will live in.
- `azurerm_subnet` — a slice of that VNet's address space (`172.16.0.0/24`) that the NIC actually attaches to. VNets are always subdivided into subnets.
- `azurerm_public_ip` — a public, internet-routable IP so you can reach the VM from outside Azure (e.g. to SSH in). Without this the VM only has a private IP. Standard SKU + static allocation.
- `azurerm_network_security_group` + its `security_rule` — a firewall. The rule here allows inbound TCP on port 22 (SSH).
- `azurerm_network_interface` — the actual virtual NIC attached to the VM, bound to the subnet and the public IP via its `ip_configuration` block.
- `azurerm_network_interface_security_group_association` — networking resources don't auto-wire together; this explicit association is what actually attaches the NSG (firewall) to the NIC.
- `random_id.random_id` + `azurerm_storage_account` — Azure storage account names must be globally unique across *all* Azure customers, hence the random suffix. This storage account isn't for your data — it's required by `boot_diagnostics` below, to capture console output if the VM fails to boot.
- `azurerm_linux_virtual_machine` — the VM itself, named `VM1`. Everything above exists to feed into this one resource: `network_interface_ids` wires in the NIC, `admin_ssh_key.public_key` wires in the key generated in `ssh.tf`, `boot_diagnostics.storage_account_uri` wires in the storage account, and `source_image_reference` picks the OS image.

Names/values below were matched to an ARM template exported from an actual portal deployment (`RG1`, South Africa North, Ubuntu 24.04) rather than generic placeholder names.
```hcl
resource "azurerm_resource_group" "rg" {
  location = var.resource_group_location
  name     = "RG1"
}

# Create virtual network
resource "azurerm_virtual_network" "my_terraform_network" {
  name                = "vnet-southafricanorth-1"
  address_space       = ["172.16.0.0/16"]
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
}

# Create subnet
resource "azurerm_subnet" "my_terraform_subnet" {
  name                 = "snet-southafricanorth-1"
  resource_group_name  = azurerm_resource_group.rg.name
  virtual_network_name = azurerm_virtual_network.my_terraform_network.name
  address_prefixes     = ["172.16.0.0/24"]
}

# Create public IPs
resource "azurerm_public_ip" "my_terraform_public_ip" {
  name                = "VM1-ip"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
  allocation_method   = "Static"
  sku                 = "Standard"
}

# Create Network Security Group and rule
resource "azurerm_network_security_group" "my_terraform_nsg" {
  name                = "VM1-nsg"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name

  security_rule {
    name                       = "SSH"
    priority                   = 300
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
}

# Create network interface
resource "azurerm_network_interface" "my_terraform_nic" {
  name                = "vm1718"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name

  ip_configuration {
    name                          = "my_nic_configuration"
    subnet_id                     = azurerm_subnet.my_terraform_subnet.id
    private_ip_address_allocation = "Dynamic"
    public_ip_address_id          = azurerm_public_ip.my_terraform_public_ip.id
  }
}

# Connect the security group to the network interface
resource "azurerm_network_interface_security_group_association" "example" {
  network_interface_id      = azurerm_network_interface.my_terraform_nic.id
  network_security_group_id = azurerm_network_security_group.my_terraform_nsg.id
}

# Generate random text for a unique storage account name
resource "random_id" "random_id" {
  keepers = {
    # Generate a new ID only when a new resource group is defined
    resource_group = azurerm_resource_group.rg.name
  }

  byte_length = 8
}

# Create storage account for boot diagnostics
resource "azurerm_storage_account" "my_storage_account" {
  name                     = "diag${random_id.random_id.hex}"
  location                 = azurerm_resource_group.rg.location
  resource_group_name      = azurerm_resource_group.rg.name
  account_tier             = "Standard"
  account_replication_type = "LRS"
}

# Create virtual machine
resource "azurerm_linux_virtual_machine" "my_terraform_vm" {
  name                  = "VM1"
  location              = azurerm_resource_group.rg.location
  resource_group_name   = azurerm_resource_group.rg.name
  network_interface_ids = [azurerm_network_interface.my_terraform_nic.id]
  size                  = "Standard_DS1_v2"

  os_disk {
    name                 = "myOsDisk"
    caching              = "ReadWrite"
    storage_account_type = "Premium_LRS"
  }

  source_image_reference {
    publisher = "canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }

  computer_name  = "VM1"
  admin_username = var.username

  admin_ssh_key {
    username   = var.username
    public_key = azapi_resource_action.ssh_public_key_gen.output.publicKey
  }

  boot_diagnostics {
    storage_account_uri = azurerm_storage_account.my_storage_account.primary_blob_endpoint
  }
}
```

**`variables.tf`** — same idea as before: parameters pulled out of the resource logic. Adds `username`, the admin account Terraform will create on the VM.
```hcl
variable "resource_group_location" {
  type        = string
  default     = "southafricanorth"
  description = "Location of the resource group."
}

variable "username" {
  type        = string
  description = "The username for the local account that will be created on the new VM."
  default     = "azureuser"
}
```

**`outputs.tf`** — exposes the resource group name (to query it afterward) and the VM's public IP (so you know where to SSH).
```hcl
output "resource_group_name" {
  value = azurerm_resource_group.rg.name
}

output "public_ip_address" {
  value = azurerm_linux_virtual_machine.my_terraform_vm.public_ip_address
}
```

---

## Run, in order

```bash
terraform init -upgrade
terraform plan -out main.tfplan
terraform apply main.tfplan
```

## Verify

```bash
resource_group_name=$(terraform output -raw resource_group_name)
az vm list \
  --resource-group $resource_group_name \
  --query "[].{\"VM Name\":name}" -o table
```

## SSH into the VM

`terraform output` (no flags) deliberately masks `ssh_private_key` as `<sensitive>` so it doesn't leak into your terminal history by accident. Ask for that specific output with `-raw` to get the real value, save it to a file, lock down its permissions (SSH refuses a key file readable by others), then connect:
```bash
terraform output -raw ssh_private_key > vm1_key.pem
chmod 600 vm1_key.pem
ssh -i vm1_key.pem azureuser@$(terraform output -raw public_ip_address)
```
The username (`azureuser@...`) must match `var.username` in `variables.tf`.

## Clean up — important, this VM costs money while running

```bash
terraform plan -destroy -out main.destroy.tfplan
terraform apply main.destroy.tfplan
```
