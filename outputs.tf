output "id" {
  description = "The Azure Resource ID of the Search Service."
  value       = azurerm_search_service.this.id
}

output "name" {
  description = "The name of the Search Service."
  value       = azurerm_search_service.this.name
}


output "location" {
  description = "Azure region the resource is deployed in, in the canonical form Azure uses. Read from the resource rather than echoed back from var.location: the provider normalises region names, so a caller writing East US and a caller writing eastus both get eastus here. Emitted so a composition can place dependent resources in the same region without re-deriving it."
  value       = azurerm_search_service.this.location
}
output "endpoint" {
  description = "The HTTPS endpoint of the Search Service (for example https://<name>.search.windows.net)."
  value       = azurerm_search_service.this.endpoint
}

output "identity_principal_id" {
  description = "The principal ID of the Search Service's managed identity, or null when no identity is configured."
  value       = try(azurerm_search_service.this.identity[0].principal_id, null)
}

output "identity_tenant_id" {
  description = "The tenant ID of the Search Service's managed identity, or null when no identity is configured."
  value       = try(azurerm_search_service.this.identity[0].tenant_id, null)
}

output "customer_managed_key_encryption_compliance_status" {
  description = "Whether all objects in the Search Service are compliant with customer-managed-key encryption requirements."
  value       = azurerm_search_service.this.customer_managed_key_encryption_compliance_status
}

output "sku" {
  value       = azurerm_search_service.this.sku
  description = "The pricing tier actually created. Read back from the resource rather than echoed from the variable, so an imported service reports its real tier. Note the force-new rule is asymmetric: upgrades within basic -> standard -> standard2 -> standard3 are in place, and every downgrade, every change involving `free`, and every change involving a storage-optimized tier replaces the service."
}

output "resource_group_name" {
  value       = azurerm_search_service.this.resource_group_name
  description = "The resource group the service was created in. Force-new: changing it replaces the service rather than moving it, discarding every index."
}

output "replica_count" {
  value       = azurerm_search_service.this.replica_count
  description = "Replicas in effect. Worth reading rather than assuming, because the provider's schema default of 1 applies when the variable is left null - and a single-replica service carries NO SLA. Microsoft requires two replicas for a read SLA and three for read-write."
}

output "partition_count" {
  value       = azurerm_search_service.this.partition_count
  description = "Partitions in effect, defaulting to 1. Multiplied with replica_count to give the billed search units, so raising both at once costs the product rather than the sum."
}

output "search_units" {
  value       = coalesce(azurerm_search_service.this.replica_count, 1) * coalesce(azurerm_search_service.this.partition_count, 1)
  description = <<-EOT
    Derived: `replica_count * partition_count`, which is the unit Azure bills
    for and the number neither input shows on its own.

    Emitted because the cost of this service is the PRODUCT of two arguments
    that are usually tuned separately and for different reasons - replicas for
    query throughput and SLA, partitions for storage and indexing. Raising each
    by one is not a small change: 2x2 is four units, not three.

    It is billed continuously at this size whether or not a query is ever run.
  EOT
}

output "hosting_mode" {
  value       = azurerm_search_service.this.hosting_mode
  description = "The hosting mode in effect. Force-new, so this is settled at creation. Note the provider compares this value case-INSENSITIVELY - the only enum on this resource that does - so an imported service may report a spelling that differs in case from the configuration without that being drift."
}

output "public_network_access_enabled" {
  value       = azurerm_search_service.this.public_network_access_enabled
  description = "Whether the public endpoint answers at all. Defaults to false here, hardening the provider's default of true. Read it together with `public_ip_firewall_is_open`, because false here means private-endpoint-only while true with no IP rules means open to every public network."
}

output "tags" {
  value       = azurerm_search_service.this.tags
  description = "The tags applied to the service. Search data-plane objects - indexes, indexers, data sources, skillsets - are not ARM resources and carry no tags, so all cost and ownership attribution attaches here."
}

output "public_ip_firewall_is_open" {
  value       = var.public_network_access_enabled && length(var.allowed_ips) == 0
  description = <<-EOT
    Derived, and emitted because an earlier revision of this module documented
    this exact state BACKWARDS.

    True means the public endpoint is enabled and no IP rules narrow it - so
    every public network can reach the service. That is the configuration the
    old documentation described as blocking all public traffic. It does the
    opposite: Microsoft's API reference says the rules "define the inbound
    network(s) with allowing access ... At the meantime, all other public IP
    networks are blocked", so the blocking exists only once rules are listed.

    False means either the public endpoint is off entirely (this module's
    default - private endpoints only) or at least one IP rule is narrowing it.
    The two are very different postures, so read
    `public_network_access_enabled` alongside this rather than treating false as
    a single state.

    Requests still authenticate either way. This is a network control, not an
    authorization one.
  EOT
}

output "entra_id_only" {
  value       = !var.local_authentication_enabled
  description = <<-EOT
    Stated positively on purpose: true means API key authentication is REFUSED
    and only Microsoft Entra ID identities can reach the data plane.

    The provider's own field is `local_authentication_enabled`, whose default is
    true; this module inverts both the default and the sense, because a
    double-negative is where a security review goes wrong. False here means
    admin and query keys still work - and should be treated as distributed.

    Reaching this state is a client migration, not a service setting: every
    application has to move to a token credential and be given a data-plane role
    (`Search Index Data Reader` to query, `Search Index Data Contributor` to
    index). Flipping the flag without that breaks them.
  EOT
}

output "emits_no_api_keys" {
  value       = true
  description = <<-EOT
    Constant true. This module emits no admin key and no query key.

    The resource exposes `primary_key`, `secondary_key` and `query_keys` as
    computed, sensitive attributes. Emitting them would copy live credentials
    into the state of every configuration that consumes this module, in addition
    to this one - and `sensitive = true` redacts plan output, it does not
    encrypt state.

    Note the keys are computed regardless of `local_authentication_enabled`, and
    Terraform reads computed attributes on every refresh. So PLAN ACCESS TO THIS
    MODULE IS KEY ACCESS, and the keys are in this module's state whether or not
    anyone asked for them. That belongs in the permissions discussion, not in a
    footnote.

    The way out is not better key handling: set `local_authentication_enabled`
    to false and assign Entra ID data-plane roles, which removes the credential
    rather than protecting it. See `entra_id_only`.
  EOT
}

output "replacement_discards_all_indexed_content" {
  value       = true
  description = <<-EOT
    Constant true, and the reason to read replacement plans on this module
    carefully.

    `name`, `location`, `resource_group_name` and `hosting_mode` are force-new,
    and `sku` is force-new in every direction except an upgrade within
    basic -> standard -> standard2 -> standard3. Any of those replaces the
    service.

    Replacing it destroys every index, indexer, data source, skillset and
    synonym map. Whatever a sibling module declares is rebuilt - but the INDEXED
    CONTENT is not, because it never lived in Terraform. It has to be
    re-ingested from the source systems, which for a large corpus is measured in
    hours and costs whatever the source systems charge to read it.

    So a plan that replaces this resource is an availability event for anything
    querying it, not a configuration change.
  EOT
}
