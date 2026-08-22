###############################################################################
# Primary identity
###############################################################################

variable "name" {
  description = <<-EOT
    Name of the Search Service. Required and force-new.

    IT IS A PUBLIC DNS LABEL. The service answers on `https://<name>.search.windows.net`, so the name
    must be globally unique across every Azure tenant, it is visible to anyone who resolves the
    endpoint, and a name someone else already holds fails at apply rather than at plan - this module
    cannot see the global namespace.

    Azure's rule is 2 to 60 characters, lowercase letters, digits and hyphens, not beginning or ending
    with a hyphen, and no consecutive hyphens. The PROVIDER applies no name validator to this resource
    at all, so without the checks below every one of those failures arrives from the API at apply.
    They are Azure's bounds rather than the provider's, and the error messages say so.

    Renaming replaces the service, and replacing it discards every index and all indexed content -
    see `replacement_discards_all_indexed_content`.
  EOT
  type        = string

  validation {
    condition     = length(var.name) >= 2 && length(var.name) <= 60
    error_message = "name must be between 2 and 60 characters (an Azure limit; the provider applies no name validation to this resource)."
  }

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.name)) && !can(regex("--", var.name))
    error_message = "name may contain only LOWERCASE letters, digits and hyphens, must not begin or end with a hyphen, and must not contain two consecutive hyphens (Azure's rule; the provider does not check it, so an uppercase name fails at apply)."
  }
}

###############################################################################
# Required placement
###############################################################################

variable "resource_group_name" {
  description = <<-EOT
    Name of the resource group the Search Service lives in. Required and force-new.

    This module does not create the resource group. Per this module suite's ownership convention a
    leaf module accepts it as a reference.

    Changing it replaces the service rather than moving it, discarding every index. The checks below
    mirror the provider's own resource-group name rule.
  EOT
  type        = string

  validation {
    condition     = length(var.resource_group_name) > 0 && length(var.resource_group_name) <= 90
    error_message = "resource_group_name must be between 1 and 90 characters."
  }

  validation {
    condition     = !endswith(var.resource_group_name, ".") && can(regex("^[-a-zA-Z0-9_.()]+$", var.resource_group_name))
    error_message = "resource_group_name may contain only alphanumeric characters, dashes, underscores, parentheses and periods, and may not end with a period."
  }
}

variable "location" {
  description = <<-EOT
    Azure region for the Search Service. Required and force-new.

    A search service cannot be moved. Changing this destroys it and builds an empty one elsewhere;
    the indexed content does not follow and has to be re-ingested from source.

    REGION DECIDES WHAT IS AVAILABLE HERE MORE THAN USUAL. Semantic ranking is offered only in some
    regions; the storage-optimized tiers are not universal; and a paired Azure AI multi-service
    account for skillsets must be in the SAME region as the service. Neither the provider nor this
    module can see any of that - each failure comes from the API at apply.

    It is also a data-residency decision: the index holds whatever your documents hold, which for most
    real deployments is the same content as the source system.

    Both the canonical form ("eastus2") and the display form ("East US 2") are accepted; the provider
    normalises before sending, which is why this module emits `location` from the created resource
    rather than echoing this value back.

    This library targets US Azure regions; `eastus`, `eastus2`, `westus2` and `centralus` are the
    conventional values.
  EOT
  type        = string

  validation {
    condition     = length(trimspace(var.location)) > 0
    error_message = "location must be a non-empty Azure region, for example \"eastus2\"."
  }
}

variable "sku" {
  description = <<-EOT
    The pricing tier of the Search Service. Required.

      free                  - shared cluster, evaluation only. One replica, one partition, no
                              semantic ranking, and NO IP FIREWALL - Microsoft does not support
                              firewall configuration on this tier at all.
      basic                 - dedicated cluster, small production workloads. Up to 3 replicas and
                              3 partitions.
      standard              - dedicated cluster, general production (S1).
      standard2             - larger dedicated cluster (S2, quota request required).
      standard3             - largest dedicated cluster (S3, quota request required); the only tier
                              that accepts hosting_mode = "HighDensity".
      storage_optimized_l1  - storage-optimized L1 (quota request required).
      storage_optimized_l2  - storage-optimized L2 (quota request required).

    THE FORCE-NEW RULE IS PRECISE AND WORTH KNOWING EXACTLY. `sku` carries no ForceNew flag in the
    schema; the behaviour comes from a `CustomizeDiff`. The provider ranks only four tiers -
    basic < standard < standard2 < standard3 - and applies the change in place ONLY when both the old
    and the new value are in that list and the new one is strictly higher. Everything else replaces
    the service:

      basic -> standard, standard -> standard2, standard2 -> standard3    in place
      any downgrade                                                       REPLACES
      any change to or from free                                          REPLACES
      any change to or from storage_optimized_l1 / _l2                    REPLACES

    Replacing a Search Service destroys every index, indexer, data source, skillset and synonym map
    in it. Those are separate resources; whatever a sibling module declares is rebuilt, and the
    indexed CONTENT is not - it has to be re-ingested from source. See
    `replacement_discards_all_indexed_content`.

    The tiers above `basic` require a quota request against the subscription before they can be
    created. Neither the provider nor this module can see the quota; the failure is at apply.
  EOT
  type        = string

  validation {
    condition = contains([
      "free",
      "basic",
      "standard",
      "standard2",
      "standard3",
      "storage_optimized_l1",
      "storage_optimized_l2",
    ], var.sku)
    error_message = "sku must be one of: free, basic, standard, standard2, standard3, storage_optimized_l1, storage_optimized_l2. The values are lowercase and case-sensitive."
  }
}

###############################################################################
# Capacity (optional)
###############################################################################

variable "replica_count" {
  description = <<-EOT
    Number of replicas to provision. Leave null to take the provider's default of 1.

    Replicas are copies of the index. They increase query throughput and are what a read SLA is
    measured against - Microsoft requires two replicas for a read SLA and three for a read-write SLA,
    so a single-replica service has no SLA at all regardless of tier.

    AN EARLIER REVISION OF THIS MODULE SAID THIS "CANNOT BE SET WHEN sku = free". THAT IS NOT TRUE,
    and it matters because the argument is not optional in the way that implies: the provider's schema
    default is 1, so a value of 1 is sent on every apply including on `free`. What the provider
    actually refuses is a value GREATER THAN 1 on free.

    The per-tier ceilings, all enforced by the provider at APPLY and all checked here at
    `terraform validate` instead:

      free    1
      basic   3
      everything else   12 (the schema's own IntBetween(1, 12))

    Scaling replicas is an in-place update and takes effect without downtime, but it is not instant -
    Azure rebalances, and the apply returns before the service is fully at the new size.
  EOT
  type        = number
  default     = null

  validation {
    condition     = var.replica_count == null ? true : (var.replica_count >= 1 && var.replica_count <= 12)
    error_message = "replica_count must be between 1 and 12 (the provider's own bound)."
  }

  validation {
    condition = (
      var.replica_count == null ? true :
      var.sku == "free" ? var.replica_count <= 1 :
      var.sku == "basic" ? var.replica_count <= 3 : true
    )
    error_message = "replica_count exceeds the tier's ceiling: 1 on the free tier, 3 on basic, 12 elsewhere. The provider enforces this at apply, so without this check the failure arrives there."
  }
}

variable "partition_count" {
  description = <<-EOT
    Number of partitions to provision. Leave null to take the provider's default of 1.

    Partitions divide the index. They provide storage and indexing throughput - not query concurrency,
    which is what `replica_count` buys. The two are multiplied for billing: a service is charged for
    `replica_count * partition_count` search units, so raising both at once costs the product, not
    the sum.

    ALLOWED VALUES ARE 1, 2, 3, 4, 6 OR 12. Note 5, 7 and 8 are absent - the set is not a range, and
    the provider enforces it.

    As with `replica_count`, an earlier revision of this module said this "cannot be set when
    sku = free". It can; the provider refuses only values GREATER THAN 1 there, and its schema default
    of 1 is sent on every apply. The real ceilings, all enforced at APPLY by the provider and moved to
    `terraform validate` here:

      free                              1
      basic                             3
      standard3 with HighDensity        3
      everything else                   12

    Partition count can be changed in place, but changing it re-partitions the index, which is a
    background operation on a live service and takes time proportional to the data.
  EOT
  type        = number
  default     = null

  validation {
    condition     = var.partition_count == null ? true : contains([1, 2, 3, 4, 6, 12], var.partition_count)
    error_message = "partition_count must be one of: 1, 2, 3, 4, 6, 12. It is a fixed set, not a range - 5, 7 and 8 are not valid."
  }

  validation {
    condition = (
      var.partition_count == null ? true :
      var.sku == "free" ? var.partition_count <= 1 :
      var.sku == "basic" ? var.partition_count <= 3 :
      var.sku == "standard3" && lower(var.hosting_mode) == "highdensity" ? var.partition_count <= 3 : true
    )
    error_message = "partition_count exceeds the ceiling for this tier and hosting mode: 1 on free, 3 on basic, and 3 on standard3 when hosting_mode is HighDensity. The provider enforces all three at apply."
  }
}

variable "hosting_mode" {
  description = <<-EOT
    Hosting mode of the Search Service. Force-new. Defaults to "Default", matching the provider.

      Default     - standard index density.
      HighDensity - high-density partitions supporting many more indexes per partition. Only accepted
                    when sku = "standard3", and it caps partition_count at 3.

    THE PROVIDER'S CHECK ON THIS FIELD IS CASE-INSENSITIVE, AND IT IS THE ONLY ONE ON THIS RESOURCE
    THAT IS. Every other enum here - `sku`, `semantic_search_sku`, `authentication_failure_mode`,
    `network_rule_bypass_option` - is case-sensitive. An earlier revision of this module checked this
    one case-sensitively too, which meant it REFUSED "highdensity" and "HIGHDENSITY", both of which
    the provider accepts. Refusing legal input is not a harmless excess of caution here: a failed
    `validation {}` blocks `terraform destroy` as well as apply, so a caller who had used the lowercase
    spelling could not manage the service through this module at all.

    The check below therefore compares case-insensitively, matching the provider, while the error
    message names the canonical spellings.

    Force-new means the density decision is made once. Moving an existing service between modes
    destroys and rebuilds it, discarding every index.
  EOT
  type        = string
  default     = "Default"

  validation {
    condition     = contains(["default", "highdensity"], lower(var.hosting_mode))
    error_message = "hosting_mode must be Default or HighDensity. The comparison is case-insensitive here because the provider's own check is - this is the only enum on this resource that ignores case."
  }

  validation {
    condition     = lower(var.hosting_mode) == "highdensity" ? var.sku == "standard3" : true
    error_message = "hosting_mode = \"HighDensity\" is only accepted with sku = \"standard3\". The provider enforces this at apply."
  }
}

variable "semantic_search_sku" {
  description = <<-EOT
    Semantic ranking tier. Leave null to disable semantic ranking.

      free     - a limited monthly allowance of semantic queries, then requests are rejected.
      standard - billed per semantic query.

    SEMANTIC RANKING IS BILLED SEPARATELY FROM THE SERVICE, on the "standard" tier, per query that
    asks for it - not per query. So the cost depends on how the application is written rather than on
    how the service is sized, and it does not appear in the search-unit charge that everything else
    on this resource drives.

    Cannot be set when `sku = "free"`; the provider refuses that at apply and the check below moves it
    to `terraform validate`.

    Semantic ranking is also region-limited, and neither the provider nor this module can see which
    regions offer it - an unsupported region fails at apply, from the API.

    Note the value "free" here is the semantic ranking tier and has nothing to do with the service
    `sku` of the same name. The two are unrelated, and setting `semantic_search_sku = "free"` on a
    paid service is a normal, sensible configuration.
  EOT
  type        = string
  default     = null

  validation {
    condition     = var.semantic_search_sku == null ? true : contains(["free", "standard"], var.semantic_search_sku)
    error_message = "semantic_search_sku must be one of: free, standard (or null to disable). The values are case-sensitive."
  }

  validation {
    condition     = var.semantic_search_sku == null ? true : var.sku != "free"
    error_message = "semantic_search_sku cannot be set when sku = \"free\". Note the two \"free\" values are unrelated: this argument is the semantic RANKING tier, and it is available on any paid service sku."
  }
}

###############################################################################
# Authentication (secure defaults)
###############################################################################

variable "local_authentication_enabled" {
  description = <<-EOT
    Whether API key ("local") authentication is accepted alongside Microsoft Entra ID.

    DEFAULTS TO FALSE, HARDENING THE PROVIDER'S OWN DEFAULT OF TRUE. With it false the service accepts
    only Entra ID identities, and the admin and query API keys stop working for access control.

    That is a change to every client, not only to the service. Search SDKs default to key-based
    authentication, so turning this off means migrating each application to `DefaultAzureCredential`
    or equivalent AND assigning the data-plane roles - `Search Index Data Reader` for queries,
    `Search Index Data Contributor` for indexing, `Search Service Contributor` for management. Plan
    that migration first and flip this second.

    The admin and query keys remain COMPUTED ATTRIBUTES on the resource whatever this is set to, which
    has a consequence for access rather than for the service: Terraform reads them on every refresh,
    so anyone who can plan this module retrieves them, and they land in state. That belongs in the
    permissions discussion rather than being discovered later. This module emits none of them - see
    `emits_no_api_keys`.

    Setting this to false also makes `authentication_failure_mode` unusable, which the provider
    refuses at plan rather than ignoring.
  EOT
  type        = bool
  default     = false
}

variable "authentication_failure_mode" {
  description = <<-EOT
    Response returned for requests that fail authentication. Leave null to use the platform default.

      http401WithBearerChallenge - returns 401 with a WWW-Authenticate challenge, which is what an
                                   Entra-ID-aware client needs in order to retry with a token.
      http403                    - returns a flat 403.

    IT IS REFUSED, NOT IGNORED, WHEN `local_authentication_enabled` IS FALSE. An earlier revision of
    this module said it was "only honored" in mixed mode, which understates it: the provider's
    `CustomizeDiff` returns an error - "'authentication_failure_mode' cannot be defined if
    'local_authentication_enabled' has been set to 'false'" - so the plan fails outright. The check
    below moves that from plan to `terraform validate`.

    Note this module defaults `local_authentication_enabled` to false, so setting this argument
    without also setting that one to true is the DEFAULT path into the failure, not an unusual one.

    The setting only makes sense in mixed mode because it describes how the service should respond
    when a request presents neither a valid key nor a valid token. With keys disabled there is only
    one authentication mechanism, and Entra ID's own semantics apply.
  EOT
  type        = string
  default     = null

  validation {
    condition     = var.authentication_failure_mode == null ? true : contains(["http401WithBearerChallenge", "http403"], var.authentication_failure_mode)
    error_message = "authentication_failure_mode must be one of: http401WithBearerChallenge, http403 (or null). The values are case-sensitive."
  }

  validation {
    condition     = var.authentication_failure_mode == null ? true : var.local_authentication_enabled
    error_message = "authentication_failure_mode requires local_authentication_enabled = true. The provider REFUSES the combination at plan - it does not ignore the setting. Note this module defaults local_authentication_enabled to false, so this is the default path into that error."
  }
}

###############################################################################
# Network exposure (secure defaults)
###############################################################################

variable "public_network_access_enabled" {
  description = <<-EOT
    Whether the Search Service is reachable over the public internet.

    DEFAULTS TO FALSE, HARDENING THE PROVIDER'S OWN DEFAULT OF TRUE. With it false, the public
    endpoint answers nothing and private endpoint connections are the exclusive access method.

    A SERVICE WITH THIS FALSE AND NO PRIVATE ENDPOINT IS NOT PRIVATE - IT IS UNREACHABLE. The private
    endpoint is a separate resource in a sibling module, and this module neither creates it nor can
    see whether one exists. Closing the public endpoint is half of private connectivity; the other
    half has to be built.

    Read this together with `allowed_ips`, because the interaction is the opposite of what the
    argument names suggest. This flag decides whether the public endpoint answers AT ALL. `allowed_ips`
    only narrows it when this is true - and an EMPTY `allowed_ips` with this true is the fully open
    configuration, not the closed one. See that variable.

    Updates in place, so tightening an existing service is cheap.
  EOT
  type        = bool
  default     = false
}

variable "allowed_ips" {
  description = <<-EOT
    Inbound IPv4 addresses or CIDR ranges permitted to reach the PUBLIC endpoint. Empty by default.

    AN EARLIER REVISION OF THIS MODULE HAD THIS EXACTLY BACKWARDS, and the error was in the dangerous
    direction. It said "an empty list with public access enabled blocks all public inbound traffic".
    IT DOES THE OPPOSITE. Microsoft's own API reference is explicit: the rules "define the inbound
    network(s) with allowing access to the search service endpoint. At the meantime, all other public
    IP networks are blocked by the firewall." The blocking is a CONSEQUENCE of listing rules. With no
    rules and `public_network_access_enabled = true`, every public network can reach the service.

    So the three real states are:

      public_network_access_enabled = false                  no public access at all. Private
                                                             endpoints only. The module's default.
      = true, allowed_ips = []                               OPEN to every public network.
      = true, allowed_ips = ["203.0.113.0/24", ...]          only those sources.

    Requests still have to authenticate whichever state applies - the firewall is a network control,
    not an authorization one - but "open" here means open, and a review that trusted the old wording
    would have recorded the middle state as the closed one.

    THE FIREWALL IS NOT SUPPORTED ON THE FREE TIER at all; Microsoft states this plainly. Entries here
    have no effect there, so the check below refuses the combination rather than letting it look
    configured.

    Each entry must be a single IPv4 address or an IPv4 CIDR range - the provider accepts nothing
    else. No IPv6, no hostnames, no service tags.
  EOT
  type        = list(string)
  default     = []

  validation {
    condition = alltrue([
      for ip in var.allowed_ips :
      can(regex("^[0-9]{1,3}[.][0-9]{1,3}[.][0-9]{1,3}[.][0-9]{1,3}(/[0-9]{1,2})?$", ip))
    ])
    error_message = "each allowed_ips entry must be an IPv4 address or an IPv4 CIDR range, for example \"203.0.113.4\" or \"203.0.113.0/24\". IPv6, hostnames and service tags are not accepted."
  }

  validation {
    condition     = length(var.allowed_ips) == length(distinct(var.allowed_ips))
    error_message = "allowed_ips must not contain duplicates - the provider stores them as a SET, so a repeat is collapsed silently rather than reported."
  }

  validation {
    condition     = length(var.allowed_ips) == 0 ? true : var.sku != "free"
    error_message = "allowed_ips has no effect on the free tier - Microsoft does not support IP firewall configuration there. Use a paid tier, or remove the entries so the configuration does not imply a control that is not in force."
  }
}

variable "network_rule_bypass_option" {
  description = <<-EOT
    Whether trusted Azure services may bypass the IP rules to reach a network-restricted service.
    Defaults to "None", matching the provider.

      None          - no bypass. The most restrictive setting, and the default.
      AzureServices - trusted Microsoft services may reach the service regardless of `allowed_ips`.

    "AzureServices" IS A CATEGORY GRANT, NOT A RESOURCE GRANT. It trusts a class of Microsoft services
    rather than a named instance of one, so it is broader than it looks and should be turned on with a
    specific need in mind - importing data through the portal's wizard, or pairing the service with an
    Azure AI multi-service account. A bypassing service still has to authenticate and still needs a
    role assignment; what it skips is the network check.

    Note this interacts with `allowed_ips` and not with `public_network_access_enabled`. With public
    access disabled entirely there are no network rules to bypass, and this setting does nothing.
  EOT
  type        = string
  default     = "None"

  validation {
    condition     = contains(["None", "AzureServices"], var.network_rule_bypass_option)
    error_message = "network_rule_bypass_option must be one of: None, AzureServices. The values are case-sensitive."
  }
}

###############################################################################
# Encryption
###############################################################################

variable "customer_managed_key_enforcement_enabled" {
  description = <<-EOT
    Whether the service REJECTS objects that are not encrypted with a customer-managed key. Defaults
    to false, matching the provider.

    NOTE WHAT THIS DOES AND DOES NOT DO. It does not turn encryption on - data is always encrypted at
    rest with a Microsoft-managed key - and it does not itself configure a customer-managed key. It is
    an ENFORCEMENT switch: with it true, any index, synonym map or other object created without a CMK
    is refused.

    The keys themselves are configured per object, on the index and synonym map resources, not here.
    So this argument's effect is entirely on OTHER resources, which is why it is easy to enable and
    hard to attribute later when object creation starts failing.

    Enable it only once every downstream object already carries a customer-managed key. Enabling it
    first does not break existing objects, but it blocks the creation of new ones - including the ones
    a sibling module is about to create in the same apply, which is how this usually surfaces.

    The compliance state is reported by the service and is emitted as
    `customer_managed_key_encryption_compliance_status`. That output is the honest answer to "is CMK
    actually in force", and it is not the same question as this flag.
  EOT
  type        = bool
  default     = false
}

###############################################################################
# Managed identity
###############################################################################

variable "identity" {
  description = <<-EOT
    Managed identity for the Search Service. Defaults to a system-assigned identity, so the empty call
    favours a managed identity over embedded credentials.

      type         = "SystemAssigned" | "UserAssigned" | "SystemAssigned, UserAssigned"
      identity_ids = user-assigned identity resource IDs, required when the type includes "UserAssigned"

    Pass `identity = null` to create the service with no managed identity.

    THE IDENTITY IS WHAT REACHES YOUR DATA. Indexers pull from Storage, Cosmos DB, SQL and elsewhere,
    and skillsets call Azure AI services; with an identity, all of that authenticates without a
    connection string in a data-source definition. That is the single biggest secret-removal available
    on this service, and it is why the default is an identity rather than none.

    It is also what reads the customer-managed key from Key Vault. That ordering argues for a
    USER-assigned identity wherever CMK is involved: a system-assigned identity does not exist until
    the service does, so it cannot be granted `get` and `unwrapKey` beforehand.

    NOTE THE COMBINED VALUE IS ONE STRING WITH A COMMA AND A SPACE, exactly
    "SystemAssigned, UserAssigned". Without the space it is a different string, refused by the provider
    as well as by the check below.
  EOT
  type = object({
    type         = string
    identity_ids = optional(list(string))
  })
  default = { type = "SystemAssigned" }

  validation {
    condition = var.identity == null || contains([
      "SystemAssigned",
      "UserAssigned",
      "SystemAssigned, UserAssigned",
    ], var.identity.type)
    error_message = "identity.type must be one of: \"SystemAssigned\", \"UserAssigned\", \"SystemAssigned, UserAssigned\" - the combined value is a single string with a comma AND a space."
  }

  validation {
    condition = (
      var.identity == null || var.identity.type == "SystemAssigned"
      ? true
      : var.identity.identity_ids != null && length(var.identity.identity_ids) > 0
    )
    error_message = "identity.identity_ids must list at least one user-assigned identity when identity.type includes \"UserAssigned\"."
  }

  validation {
    condition = (
      var.identity == null || var.identity.type != "SystemAssigned"
      ? true
      : var.identity.identity_ids == null || length(var.identity.identity_ids) == 0
    )
    error_message = "identity.identity_ids must be null or empty when identity.type is \"SystemAssigned\" - the provider rejects user-assigned IDs on a purely system-assigned identity."
  }

  validation {
    condition = var.identity == null || var.identity.identity_ids == null ? true : alltrue([
      for i in var.identity.identity_ids :
      can(regex("^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft[.]ManagedIdentity/userAssignedIdentities/[^/]+$", i))
    ])
    error_message = "each identity.identity_ids entry must be a full user-assigned identity resource ID ending in /providers/Microsoft.ManagedIdentity/userAssignedIdentities/<name> - not a client ID and not a principal ID."
  }
}

###############################################################################
# Universal tail
###############################################################################

variable "tags" {
  description = <<-EOT
    Tags to apply to the Search Service. They update in place.

    They apply to the SERVICE only. Indexes, indexers, data sources, skillsets and synonym maps are
    Search data-plane objects rather than ARM resources and carry no tags - there is nothing to pass
    through, so nothing is being withheld. All cost and ownership attribution attaches here, at the
    one resource that is billed.

    Worth an owner tag more than usual, because the bill is driven by
    `replica_count * partition_count` search units and is charged whether or not a single query is
    ever run - so an over-provisioned or forgotten service costs the same as a busy one.

    The limits checked below are Azure's own and are not enforced by the provider: at most 50 tags per
    resource, keys up to 512 characters, values up to 256.
  EOT
  type        = map(string)
  default     = {}

  validation {
    condition     = length(var.tags) <= 50
    error_message = "tags may contain at most 50 entries (an Azure limit, not enforced by the provider)."
  }

  validation {
    condition     = length([for k, v in var.tags : k if length(k) > 512 || length(v) > 256]) == 0
    error_message = "each tag key may be at most 512 characters and each tag value at most 256 (Azure limits, not enforced by the provider)."
  }
}

variable "timeouts" {
  description = <<-EOT
    Optional operation timeouts, for example "30m".

    Creating a Search Service is usually a few minutes. What takes longer, and what a generous value
    here does NOT cover, is everything after it: building indexes, running indexers and re-ingesting
    content are data-plane operations on other resources with their own timeouts, and they are where
    a real deployment spends its time.

    Scaling `replica_count` or `partition_count` is an in-place update that returns before Azure has
    finished rebalancing, so a successful apply does not mean the service is at its new size yet.

    Several arguments here are force-new - `name`, `location`, `resource_group_name`, `hosting_mode`,
    and `sku` in most directions - so the delete timeout is exercised more often than the argument
    list suggests. A replacement is a full delete followed by a full create.

    OBJECT-TYPE CONVERSION SILENTLY DISCARDS UNKNOWN KEYS, so a misspelled key is dropped with no
    error and the provider default applies as though nothing were set.
  EOT
  type = object({
    create = optional(string)
    read   = optional(string)
    update = optional(string)
    delete = optional(string)
  })
  default = null

  validation {
    condition = var.timeouts == null ? true : length([
      for v in [var.timeouts.create, var.timeouts.read, var.timeouts.update, var.timeouts.delete] :
      v if v != null && !can(regex("^(0|([0-9]+([.][0-9]+)?(ns|us|ms|s|m|h))+)$", v))
    ]) == 0
    error_message = "each timeout must be a Go duration such as \"30s\", \"30m\" or \"2h\"."
  }

  validation {
    condition = var.timeouts == null ? true : length([
      for v in [var.timeouts.create, var.timeouts.read, var.timeouts.update, var.timeouts.delete] :
      v if v != null && can(regex("^0+(s|m|h)$", v))
    ]) == 0
    error_message = "a timeout of zero is always a mistake - it aborts the operation immediately rather than disabling the limit. Omit the key to take the provider default."
  }
}
