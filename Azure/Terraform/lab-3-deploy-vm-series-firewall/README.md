# Deploy a Standalone Palo Alto VM-Series Firewall

Palo Alto's `vmseries` Terraform module deploys their commercial NGFW appliance on Azure. Two things matter before touching any of this for real:

- **It costs money continuously while it exists** — PAYG licensing (`bundle1`) bills roughly $0.90/hr for the software on top of the VM compute cost, in addition to whatever the chosen VM size costs. There's no free tier.
- **Its management interface is a real attack surface.** This is a firewall's own control plane, not a throwaway practice VM — exposing it carelessly is a real risk, not a hypothetical one.

The module itself isn't meant to be used standalone according to its own docs — it expects a VNet and subnets to already exist, built separately. Everything here lives in one directory/one Terraform state: the network resources (`network.tf`) and the firewall itself (`firewall.tf`) are split into separate files purely for readability, but they're applied together in a single `init`/`plan`/`apply`, so the firewall's resources reference the network's resources directly — no `data` source lookups needed.

## Prerequisites

Accept the Azure Marketplace terms for the image once per subscription — Terraform can't do this step, and deployment fails without it:
```bash
az vm image terms accept --publisher paloaltonetworks --offer vmseries-flex --plan bundle1
```

---

## The files

**`providers.tf`** — `azurerm` plus `azapi` (to generate an SSH key pair; `azurerm` doesn't do that itself).
```hcl
terraform {
  required_version = ">=1.5, <2.0"

  required_providers {
    azapi = {
      source  = "azure/azapi"
      version = "~>1.5"
    }
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~>5.0"
    }
  }
}

provider "azurerm" {
  features {}
}
```

**`ssh.tf`** — Azure generates the key pair itself; both halves get surfaced as outputs since there's no other way to retrieve the private key afterward.
```hcl
resource "azapi_resource_action" "ssh_public_key_gen" {
  type        = "Microsoft.Compute/sshPublicKeys@2022-11-01"
  resource_id = azapi_resource.ssh_public_key.id
  action      = "generateKeyPair"
  method      = "POST"

  response_export_values = ["publicKey", "privateKey"]
}

resource "azapi_resource" "ssh_public_key" {
  type      = "Microsoft.Compute/sshPublicKeys@2022-11-01"
  name      = "PA-FW1-ssh-key"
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

**`network.tf`** — the resource group, VNet, and all three subnets — management, untrust (internet-facing side), and trust (internal side). No NICs or public IPs here; the `vmseries` module in `firewall.tf` creates those itself from these subnets.
```hcl
resource "azurerm_resource_group" "rg" {
  name     = var.resource_group_name
  location = var.resource_group_location
}

resource "azurerm_virtual_network" "vnet" {
  name                = var.virtual_network_name
  address_space       = ["10.0.0.0/16"]
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
}

resource "azurerm_subnet" "mgmt" {
  name                 = "PA-FW-MGMT-SUBNET"
  resource_group_name  = azurerm_resource_group.rg.name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = ["10.0.0.0/24"]
}

resource "azurerm_subnet" "untrust" {
  name                 = "PA-FW-UNTRUST-SUBNET"
  resource_group_name  = azurerm_resource_group.rg.name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = ["10.0.1.0/24"]
}

resource "azurerm_subnet" "trust" {
  name                 = "PA-FW-TRUST-SUBNET"
  resource_group_name  = azurerm_resource_group.rg.name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = ["10.0.2.0/24"]
}
```

**`firewall.tf`** — the NSGs, then the module call itself, referencing `network.tf`'s resources directly since everything shares one state. Management gets its own NSG; untrust and trust get NSGs with no custom rules at all, relying entirely on Azure's implicit default rules (deny inbound from outside the VNet, allow outbound, allow Azure load balancer traffic) — real security policy for the firewall's data path is configured inside PAN-OS itself, not here. The `vmseries` module creates its own NICs and public IPs for all three interfaces from the `interfaces` list below — nothing to declare separately for those.
```hcl
resource "azurerm_network_security_group" "mgmt_nsg" {
  name                = "PA-FW1-nsg"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name

  security_rule {
    name                       = "SSH_for_CLI"
    priority                   = 1010
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "HTTPS_for_MGMT"
    priority                   = 1020
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "443"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
}

resource "azurerm_network_security_group" "untrust_nsg" {
  name                = "basicNsgPA-FW-UNTRUST-NIC"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
}

resource "azurerm_network_security_group" "trust_nsg" {
  name                = "basicNsgPA-FW-TRUST-NIC"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
}

# The module creates the NICs and public IPs itself from `interfaces`, below —
# nothing to declare separately for those. `authentication`, `image`,
# `virtual_machine`, and `interfaces` are nested objects the module defines,
# not flat variables.
module "vmseries" {
  source  = "PaloAltoNetworks/swfw-modules/azurerm//modules/vmseries"
  version = "~>3.3"

  name                = "PA-FW1"
  resource_group_name = azurerm_resource_group.rg.name
  region              = azurerm_resource_group.rg.location

  authentication = {
    username                        = var.admin_username
    ssh_keys                        = [azapi_resource_action.ssh_public_key_gen.output.publicKey]
    disable_password_authentication = true
  }

  image = {
    version                 = "latest"
    sku                     = "bundle1"
    enable_marketplace_plan = true
  }

  virtual_machine = {
    size                   = "Standard_D3_v2"
    zone                   = null
    disk_name              = "PA-FW1-osdisk"
    disk_type              = "StandardSSD_LRS"
    identity_type          = null
    accelerated_networking = true
  }

  interfaces = [
    {
      name      = "management"
      subnet_id = azurerm_subnet.mgmt.id
      ip_configurations = {
        primary = {
          create_public_ip   = true
          public_ip_name     = "PA-FW1-MGMT-PIP1"
          private_ip_address = "10.0.0.4"
        }
      }
    },
    {
      name      = "untrust"
      subnet_id = azurerm_subnet.untrust.id
      ip_configurations = {
        primary = {
          create_public_ip   = true
          public_ip_name     = "PA-FW-UNTRUST-PIP1"
          private_ip_address = "10.0.1.4"
        }
      }
    },
    {
      name      = "trust"
      subnet_id = azurerm_subnet.trust.id
      ip_configurations = {
        primary = {
          create_public_ip   = false
          private_ip_address = "10.0.2.4"
        }
      }
    }
  ]
}

# The module doesn't attach NSGs itself (its `interfaces` schema has no NSG
# field) — these associations wire up the NSGs above to the NICs the module
# just created, keyed by the same interface names used above.
resource "azurerm_network_interface_security_group_association" "mgmt_nsg_assoc" {
  network_interface_id      = module.vmseries.interfaces["management"].id
  network_security_group_id = azurerm_network_security_group.mgmt_nsg.id
}

resource "azurerm_network_interface_security_group_association" "untrust_nsg_assoc" {
  network_interface_id      = module.vmseries.interfaces["untrust"].id
  network_security_group_id = azurerm_network_security_group.untrust_nsg.id
}

resource "azurerm_network_interface_security_group_association" "trust_nsg_assoc" {
  network_interface_id      = module.vmseries.interfaces["trust"].id
  network_security_group_id = azurerm_network_security_group.trust_nsg.id
}
```

A few fields in the module call worth calling out, confirmed against a real deployment of this same image rather than guessed:
- `image.sku = "bundle1"` overrides the module's default of `"byol"` — without a license of your own, `byol` (bring-your-own-license) won't activate. `bundle1` is PAYG, the cheapest NGFW tier.
- `image.version = "latest"` is valid and resolves to whatever PAN-OS version the Marketplace currently offers — no separate version lookup needed.
- `interfaces` nests `ip_configurations` as a *map*, not flat fields directly on the interface — a detail that's easy to get wrong copying from older examples of this module, since the schema changed between versions.
- `private_ip_address` inside each `ip_configurations` entry sets a static private IP; left unset, Azure assigns one dynamically. All three interfaces here are pinned to `.4` in their subnet — the first address Azure actually allows assigning (it reserves `.0`–`.3` in every subnet).
- A real deployment checked directly in Azure had accelerated networking enabled only on its management NIC, and disabled on untrust/trust. This module applies one `accelerated_networking` setting VM-wide across every interface it creates, so an exact per-NIC match isn't possible through it — `true` is used here since it's generally the recommended setting for all interfaces anyway.

**`variables.tf`**
```hcl
variable "resource_group_name" {
  type        = string
  default     = "RG1"
  description = "Name for the resource group this configuration creates."
}

variable "resource_group_location" {
  type        = string
  default     = "southafricanorth"
  description = "Location of the resource group."
}

variable "virtual_network_name" {
  type        = string
  default     = "VNET1"
  description = "Name for the VNet this configuration creates."
}

variable "admin_username" {
  type        = string
  default     = "silesio"
  description = "Initial PAN-OS admin username."
}
```

**`outputs.tf`**
```hcl
output "resource_group_name" {
  value = azurerm_resource_group.rg.name
}

output "mgmt_ip_address" {
  value = module.vmseries.mgmt_ip_address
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
terraform output -raw mgmt_ip_address
```
Browse to `https://<that-ip>` and log in with the admin username set above. PAN-OS appliances take several minutes to finish booting before the UI responds — a connection refused or timeout right after `apply` finishes is normal, not a failure.

To actually SSH in:
```bash
terraform output -raw ssh_private_key > pa-fw1_key.pem
chmod 600 pa-fw1_key.pem
ssh -i pa-fw1_key.pem <admin_username>@$(terraform output -raw mgmt_ip_address)
```

PAN-OS requires a password change on the admin account before anything else is usable from the CLI. `commit` is required — nothing takes effect until committed, including this:
```
> configure
# set mgt-config users <admin_username> password
# commit
# exit
```

Terraform doesn't print a total deploy duration, only per-resource times during `apply`. To get the actual wall-clock time Azure took, read it back from the activity log — the earliest and latest `write` events for the resource group bound the whole deployment:
```bash
az monitor activity-log list --resource-group RG1 --offset 2h \
  --query "sort_by([?contains(operationName.value, 'write')], &eventTimestamp)[].{time:eventTimestamp, resource:resourceId, status:status.value}" \
  -o tsv | tail -1
az monitor activity-log list --resource-group RG1 --offset 2h \
  --query "sort_by([?contains(operationName.value, 'write')], &eventTimestamp)[].{time:eventTimestamp, resource:resourceId, status:status.value}" \
  -o tsv | head -1
```
The first line's timestamp is when the earliest resource started; the last line's is when the final resource (the VM itself) reached `Succeeded`.

## Clean up

```bash
terraform plan -destroy -out main.destroy.tfplan
terraform apply main.destroy.tfplan
```
