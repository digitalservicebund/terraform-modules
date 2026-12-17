locals {
  # If database_names is empty, default to a set containing just the instance name.
  # Otherwise, use the provided set.
  databases      = length(var.database_names) == 0 ? toset([var.name]) : var.database_names
  admin_username = coalesce(try(var.admin_user.name, null), var.name)
  admin_secret_path = coalesce(
    try(trimspace(var.admin_user.secret_manager_path), null),
    "postgres/${local.admin_username}"
  )

  additional_users_map = { for u in var.additional_users : u.name => u }

  user_secret_paths = {
    for k, u in local.additional_users_map :
    k => coalesce(
      try(trimspace(u.secret_manager_path), null),
      "postgres/${u.name}"
    )
  }

  yaml_autocreate_warning = <<-EOT
    ###
    # DO NOT EDIT MANUALLY
    # THIS FILE IS MANAGED BY TERRAFORM
    ###
  EOT

  external_secret_data = concat(
    [
      { secretKey = "${local.admin_username}_user", key = local.admin_secret_path, property = "username" },
      { secretKey = "${local.admin_username}_password", key = local.admin_secret_path, property = "password" },
    ],
    flatten([
      for k, u in local.additional_users_map : [
        { secretKey = "${u.name}_user", key = local.user_secret_paths[k], property = "username" },
        { secretKey = "${u.name}_password", key = local.user_secret_paths[k], property = "password" },
      ]
    ])
  )

  # Pre-rendered ExternalSecret data entries, indented for placement below "spec.data".
  external_secret_data_yaml = join("\n", [
    for entry in local.external_secret_data : format(
      "    - remoteRef:\n        key: %s\n        property: %s\n      secretKey: %s",
      jsonencode(entry.key), jsonencode(entry.property), jsonencode(entry.secretKey)
    )
  ])

  metrics_access_enabled = var.metrics_role_id != null && var.metrics_sa_email != null

  # Admin user is owner by default, additional users can be owners of specific databases if specified in the additional_users list.
  database_owners = merge(
    { for db_name in local.databases : db_name => local.admin_username },
    { for k, u in local.additional_users_map : u.owner_of => u.name if try(u.owner_of, null) != null && contains(local.databases, try(u.owner_of, "")) }
  )
}

resource "stackit_postgresflex_instance" "this" {
  project_id      = var.project_id
  name            = var.name
  retention_days  = var.retention_days
  backup_schedule = var.backup_schedule
  network = {
    acl = var.acls
  }
  flavor_id = var.flavor_id
  storage = {
    class = var.disk_type
    size  = var.disk_size
  }
  version = var.engine_version
}

resource "stackit_postgresflex_user" "admin" {
  project_id  = var.project_id
  instance_id = stackit_postgresflex_instance.this.instance_id
  roles       = ["login", "createdb"]
  username    = local.admin_username
}

resource "stackit_postgresflex_database" "database" {
  for_each = local.databases # Simple set iteration

  # Explicitly declare dependencies to ensure users are created before databases
  depends_on = [
    stackit_postgresflex_user.admin,
    stackit_postgresflex_user.user
  ]

  project_id  = var.project_id
  instance_id = stackit_postgresflex_instance.this.instance_id
  name        = each.key
  owner       = local.database_owners[each.key]
}

resource "stackit_postgresflex_user" "user" {
  for_each = local.additional_users_map

  project_id  = var.project_id
  instance_id = stackit_postgresflex_instance.this.instance_id
  roles       = ["login"]
  username    = each.value.name
}

resource "vault_kv_secret_v2" "postgres_admin_credentials" {
  # Create only if enabled
  count = var.manage_user_password ? 1 : 0

  mount = var.secret_manager_instance_id
  name  = local.admin_secret_path

  data_json = jsonencode({
    username = stackit_postgresflex_user.admin.username
    password = stackit_postgresflex_user.admin.password
    host     = stackit_postgresflex_instance.this.connection_info.write.host
  })
}

resource "vault_kv_secret_v2" "postgres_user_credentials" {
  for_each = var.manage_user_password ? local.additional_users_map : {}

  mount = var.secret_manager_instance_id
  name  = local.user_secret_paths[each.key]

  data_json = jsonencode({
    username = stackit_postgresflex_user.user[each.key].username
    password = stackit_postgresflex_user.user[each.key].password
    host     = stackit_postgresflex_instance.this.connection_info.write.host
  })
}

resource "local_file" "external_secret_manifest" {
  count = var.manage_user_password && var.enable_manifest_creation ? 1 : 0

  lifecycle {
    precondition {
      # Only create the file if manage_user_password and enable_manifest_creation are set (otherwise the resource
      # would not be created at all) and error out if the filename was not provided.
      condition     = var.external_secret_manifest != null && var.kubernetes_namespace != null
      error_message = "You enabled 'manage_user_password' but did not provide 'external_secret_manifest' and/or 'kubernetes_namespace'. Please add them to your module call or disable the manifest creation with 'enable_manifest_creation = false'."
    }
  }

  filename = var.external_secret_manifest

  # Rendered from a template instead of yamlencode(), because yamlencode() does not indent
  # sequence items, which conflicts with prettier's formatting. Values are quoted via jsonencode().
  content = <<-EOT
    ${local.yaml_autocreate_warning}apiVersion: "external-secrets.io/v1"
    kind: "ExternalSecret"
    metadata:
      name: "database-credentials"
      namespace: ${jsonencode(var.kubernetes_namespace)}
    spec:
      data:
    ${local.external_secret_data_yaml}
      refreshInterval: "15m"
      secretStoreRef:
        kind: "SecretStore"
        name: ${jsonencode(var.external_secret_store_name)}
  EOT
}

resource "local_file" "config_map_manifest" {
  count = var.config_map_manifest != null ? 1 : 0

  lifecycle {
    precondition {
      condition     = var.kubernetes_namespace != null
      error_message = "You enabled 'config_map_manifest' but did not provide 'kubernetes_namespace'."
    }
  }

  filename = var.config_map_manifest

  content = format("%s%s", local.yaml_autocreate_warning, join("\n---\n", [
    for db_name in local.databases : yamlencode({
      apiVersion = "v1"
      kind       = "ConfigMap"
      metadata = {
        name      = "database-config-${db_name}"
        namespace = var.kubernetes_namespace
      }
      data = {
        "database.name" = db_name
        "database.host" = stackit_postgresflex_instance.this.connection_info.write.host
        "database.port" = tostring(stackit_postgresflex_instance.this.connection_info.write.port)
      }
    })
  ]))
}

resource "stackit_authorization_project_role_assignment" "postgres_flex_metrics_access" {
  count = local.metrics_access_enabled ? 1 : 0

  resource_id = var.project_id
  role        = var.metrics_role_id
  subject     = var.metrics_sa_email
}
