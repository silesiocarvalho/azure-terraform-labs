output "resource_group_name" {
  value = azurerm_resource_group.rg.name
}

output "mgmt_ip_address" {
  value = module.vmseries.mgmt_ip_address
}
