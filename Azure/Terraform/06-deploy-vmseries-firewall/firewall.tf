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
