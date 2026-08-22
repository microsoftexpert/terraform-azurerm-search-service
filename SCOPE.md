# SCOPE — terraform-azurerm-search-service

## Design intent
Manages an Azure AI Search service. The single resource `azurerm_search_service` is named `this`. Secure by default: the empty call yields a private, Entra-ID-only service, and every relaxation is an explicit caller opt-in. This is a standalone primitive; cross-cutting concerns (diagnostics, private endpoints, data-plane RBAC) are composed from sibling modules and consumed by `id`.

## In scope
- `azurerm_search_service` — a single resource named `this`.

## 🔑 Required Azure RBAC Roles / Permissions
- **Search Service Contributor** on the target resource group (or a custom role granting `Microsoft.Search/searchServices/*`) to create and manage the service.
- Data-plane access for consumers is a separate concern: assign **Search Index Data Reader** or **Search Index Data Contributor** to consuming identities via `terraform-azurerm-role-assignments`, scoped to this service's `id`.

## Azure Prerequisites
- An existing resource group in a supported US Azure region (this module does not create it).
- The `Microsoft.Search` resource provider registered on the target subscription.
- A submitted quota-increase request for the `standard2`, `standard3`, `storage_optimized_l1`, and `storage_optimized_l2` tiers.
- The caller configures the `provider "azurerm" { features {} }` block, auth, and subscription; the module declares none of these.

## Emits
| Output | Description | Consumed by |
|---|---|---|
| `id` | Search Service Resource ID (first) | role-assignments, private-endpoint, diagnostics |
| `name` | Search Service name | diagnostics / tagging |
| `location` | Azure region, in the canonical form Azure uses. | compositions placing dependent resources |
| `endpoint` | HTTPS query endpoint | application / RAG workload |
| `identity_principal_id` | Managed identity principal ID | role-assignments on Storage / Cosmos DB / Key Vault |
| `identity_tenant_id` | Managed identity tenant ID | cross-tenant references |
| `customer_managed_key_encryption_compliance_status` | CMK compliance status | governance reporting |

> No plaintext secret is emitted. The computed admin keys (`primary_key`, `secondary_key`) and `query_keys` are deliberately not surfaced; any unavoidable secret output would be marked `sensitive = true`.

## Provider gotchas
- `name`, `resource_group_name`, and `location` are effectively immutable — changing any of them forces replacement.
- `hosting_mode` is force-new, and `HighDensity` is only accepted when `sku = "standard3"` (partition ceiling of 3).
- `sku` changes are partly force-new: tier upgrades within Basic and Standard apply in place, while downgrades and any change to or from the `free` or storage-optimized tiers force replacement.
- `semantic_search_sku` cannot be set on the `free` tier - the provider refuses it at apply.
- `replica_count` and `partition_count` CAN be set on `free`; only values greater than 1 are refused,
  and the provider's schema default of 1 is sent on every apply regardless. An earlier revision of
  this document said otherwise. The real ceilings are: replicas 1 on free, 3 on basic, 12 elsewhere;
  partitions 1 on free, 3 on basic, 3 on standard3 with HighDensity, 12 elsewhere.
- `allowed_ips` with `public_network_access_enabled = true` and an EMPTY list leaves the service open
  to every public network. Listing rules is what blocks everything else; an empty list blocks nothing.
  The module emits `public_ip_firewall_is_open` for this.
- The IP firewall is not supported on the `free` tier.
- `authentication_failure_mode` is REFUSED at plan when `local_authentication_enabled` is false, not
  ignored - and this module defaults that flag to false.
- `hosting_mode` is the only enum on this resource the provider compares case-insensitively; the
  module now matches that rather than refusing spellings the provider accepts.
- `allowed_ips` are honored only when `public_network_access_enabled = true`; with public access disabled, only private endpoint connections are accepted.
- `authentication_failure_mode` is honored only when `local_authentication_enabled = true`.
- Secure default in effect: `public_network_access_enabled = false` and `local_authentication_enabled = false`.
- The provider will not initialize without a caller-side `features {}` block; that belongs to the root module, not here.

## Design decisions
- Per this module suite's single-primary-resource convention, the resource is named `this`.
- Per this suite's secure-by-default convention, the empty call produces the hardened resource: private network access, Entra-ID-only authentication, no service bypass, and a system-assigned managed identity. Each relaxation (public access, API-key auth, trusted-service bypass, CMK enforcement) is an explicit caller opt-out.
- Per this suite's secret-handling convention, API keys are neither accepted as input nor emitted as output; data-plane access is expected to run through Entra ID role assignments against the service `id`.
- These are this module suite's conventions; all argument facts are confirmed against the live provider schema.
