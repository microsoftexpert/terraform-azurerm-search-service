resource "azurerm_search_service" "this" {
  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  sku                 = var.sku

  # Capacity (null lets the platform apply its default; unset for the free tier).
  replica_count       = var.replica_count
  partition_count     = var.partition_count
  hosting_mode        = var.hosting_mode
  semantic_search_sku = var.semantic_search_sku

  # Authentication — Entra-ID-only by default.
  local_authentication_enabled = var.local_authentication_enabled
  authentication_failure_mode  = var.authentication_failure_mode

  # Network exposure — private by default.
  public_network_access_enabled = var.public_network_access_enabled
  allowed_ips                   = var.allowed_ips
  network_rule_bypass_option    = var.network_rule_bypass_option

  # Encryption posture.
  customer_managed_key_enforcement_enabled = var.customer_managed_key_enforcement_enabled

  dynamic "identity" {
    for_each = var.identity != null ? [var.identity] : []
    content {
      type         = identity.value.type
      identity_ids = try(identity.value.identity_ids, null)
    }
  }

  tags = var.tags

  dynamic "timeouts" {
    for_each = var.timeouts != null ? [var.timeouts] : []
    content {
      create = try(timeouts.value.create, null)
      read   = try(timeouts.value.read, null)
      update = try(timeouts.value.update, null)
      delete = try(timeouts.value.delete, null)
    }
  }
}
