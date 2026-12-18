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
