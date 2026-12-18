# Create a Resource Group

Files are split by convention (not all in one `main.tf`) — Terraform doesn't care about filenames, it loads every `.tf` file in the directory and merges them into one configuration. The split exists purely for human readability: each file has one job.

## The files

**`providers.tf`** — *which Terraform plugins to use, and how to talk to Azure.*
Terraform's core has no built-in knowledge of Azure — that logic lives in a separate plugin called a "provider." This file declares which providers this project needs (`azurerm` for Azure resources, `random` for generating random names) and pins acceptable version ranges, so `terraform init` downloads the right plugin and nobody's config silently breaks when a new major version ships. The `provider "azurerm" { features {} }` block configures that plugin — `features {}` is required even empty, and because it's blank, the provider falls back to your `az login` session for credentials rather than needing secrets in the file.
```hcl
terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~>4.0"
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

**`main.tf`** — *the actual infrastructure: what gets created.*
Two `resource` blocks, each with the shape `resource "<type>" "<local_name>"`. The type (`random_pet`, `azurerm_resource_group`) comes from the provider and determines what fields are valid — they're defined by the provider's schema (see the registry docs). The local name (`rg_name`, `example`) is just a label *within this config* so other blocks can reference it, e.g. `random_pet.rg_name.id`.
- `random_pet` generates a human-readable random name (like `well-lively-moth`) — purely so the resource group name is guaranteed unique in your subscription without you having to think of one.
- `azurerm_resource_group` is the real Azure resource. A resource group is Azure's basic container — everything else you create later (storage, VMs, etc.) has to live inside one. `location` and `name` are required arguments for this resource type; here `name` is wired to the random name generated above instead of being hardcoded.
```hcl
# Create a random name for the resource group using random_pet
resource "random_pet" "rg_name" {
  prefix = var.resource_group_name_prefix
}

# Create a resource group using the generated random name
resource "azurerm_resource_group" "example" {
  location = var.resource_group_location
  name     = random_pet.rg_name.id
}
```

**`variables.tf`** — *inputs you can change without editing the resource logic.*
`variable` blocks declare parameters with a type, default, and description. `main.tf` references them via `var.resource_group_location` etc. instead of hardcoding `"eastus"` directly into the resource. The benefit: anyone (including future-you) can override the region or name prefix — via a `terraform.tfvars` file, `-var` flag, or env var — without touching the file that defines *what* gets created. It's the same separation-of-concerns idea as config vs. code.
```hcl
variable "resource_group_location" {
  type        = string
  default     = "eastus"
  description = "Location of the resource group."
}

variable "resource_group_name_prefix" {
  type        = string
  default     = "rg"
  description = "Prefix of the resource group name that's combined with a random ID so name is unique in your Azure subscription."
}
```

**`outputs.tf`** — *values Terraform prints after `apply`, and that other code can read.*
Since the resource group's name is randomly generated, you don't know it ahead of time — `output` exposes it after creation so you (or a script, via `terraform output -raw resource_group_name`) can retrieve it without manually checking the Azure Portal. Outputs are also how separate Terraform configs pass values to each other later on.
```hcl
output "resource_group_name" {
  value = azurerm_resource_group.example.name
}
```

## Run, in order

```bash
terraform init -upgrade
terraform plan -out main.tfplan
terraform apply main.tfplan
```

## Verify

```bash
resource_group_name=$(terraform output -raw resource_group_name)
az group show --name $resource_group_name
```

## Clean up

```bash
terraform plan -destroy -out main.destroy.tfplan
terraform apply main.destroy.tfplan
```
