mock_provider "stackit" {
  mock_resource "stackit_postgresflex_instance" {
    defaults = {
      instance_id = "aeac146a-97d6-4677-91eb-6ab5f8b0c202"
      connection_info = {
        write = {
          host = "postgres.stackit.internal"
          port = 5432
        }
      }
    }
  }
  mock_resource "stackit_postgresflex_user" {
    defaults = {
      password = "password"
    }
  }
  mock_resource "stackit_postgresflex_database" {}
}

mock_provider "vault" {
  mock_resource "vault_kv_secret_v2" {}
}

variables {
  project_id     = "aeac146a-97d6-4677-91eb-6ab5f8b0c202"
  name           = "test-postgres"
  engine_version = "17"
  flavor_id      = "2.4"
  disk_size      = 10
  acls           = ["10.0.0.0/16"]
}

# --- Test 1: Basic Creation ---
run "basic_creation" {
  command = apply

  variables {
    manage_user_password = false
  }

  assert {
    condition     = stackit_postgresflex_instance.this.project_id == "aeac146a-97d6-4677-91eb-6ab5f8b0c202"
    error_message = "Project ID should match input"
  }

  assert {
    condition     = stackit_postgresflex_instance.this.flavor_id == "2.4"
    error_message = "Flavor ID should match input"
  }

  assert {
    condition     = stackit_postgresflex_instance.this.version == "17"
    error_message = "Version should be '17'"
  }

  assert {
    condition     = stackit_postgresflex_instance.this.storage.size == 10
    error_message = "Storage size should be 10"
  }

  assert {
    condition     = length(stackit_postgresflex_instance.this.network.acl) == 1
    error_message = "ACL length should match input"
  }
  assert {
    condition     = stackit_postgresflex_instance.this.network.acl[0] == "10.0.0.0/16"
    error_message = "ACLs should match input"
  }

  assert {
    condition     = stackit_postgresflex_user.admin.username == "test-postgres"
    error_message = "Admin username should be 'test-postgres'"
  }

  assert {
    condition     = stackit_postgresflex_database.database["test-postgres"].owner == stackit_postgresflex_user.admin.username
    error_message = "The database owner should be the user created by this module"
  }

  assert {
    condition     = output.address == "postgres.stackit.internal"
    error_message = "The address output should be set correctly"
  }

  assert {
    condition     = nonsensitive(output.credentials["test-postgres"]) == "password"
    error_message = "Admin user and password should be available"
  }
}

run "multiple_databases" {
  variables {
    database_names       = ["foo", "bar"]
    manage_user_password = false
  }

  assert {
    condition     = stackit_postgresflex_database.database["foo"].owner == stackit_postgresflex_user.admin.username
    error_message = "The database owner should be the user created by this module"
  }

  assert {
    condition     = stackit_postgresflex_database.database["bar"].owner == stackit_postgresflex_user.admin.username
    error_message = "The database owner should be the user created by this module"
  }
}

run "multiple_users" {
  variables {
    admin_user = {
      name = "admin"
    }
    additional_users = [
      { name = "lorem" },
      { name = "ipsum" }
    ]
    manage_user_password = false
  }

  assert {
    condition     = stackit_postgresflex_user.admin.username == "admin"
    error_message = "Admin username should be 'admin'"
  }

  assert {
    condition     = stackit_postgresflex_user.user["lorem"].username == "lorem"
    error_message = "User username should be 'lorem'"
  }

  assert {
    condition     = stackit_postgresflex_user.user["ipsum"].username == "ipsum"
    error_message = "User username should be 'ipsum'"
  }

  assert {
    condition     = toset(keys(output.users)) == toset(["admin", "lorem", "ipsum"])
    error_message = "users output should contain the admin and all additional users"
  }

  assert {
    condition     = output.users["lorem"].secret_path == null
    error_message = "secret_path should be null if manage_user_password is false"
  }

  assert {
    condition     = output.secret_manager_mount == null
    error_message = "secret_manager_mount should be null if manage_user_password is false"
  }
}

run "database_owner_override" {
  variables {
    database_names = ["foo", "bar"]
    admin_user = {
      name = "admin"
    }
    additional_users = [
      { name = "lorem", owner_of = "foo" },
      { name = "ipsum" }
    ]
    manage_user_password = false
  }

  assert {
    condition     = stackit_postgresflex_database.database["foo"].owner == "lorem"
    error_message = "Database 'foo' should be owned by 'lorem' via owner_of"
  }

  assert {
    condition     = stackit_postgresflex_database.database["bar"].owner == "admin"
    error_message = "Database 'bar' should still be owned by the admin user"
  }
}

run "secrets_and_manifest" {
  command = apply

  variables {
    name = "test-secrets"
    admin_user = {
      name = "root"
    }
    additional_users = [
      { name = "lorem" }
    ]
    manage_user_password       = true
    secret_manager_instance_id = "mock-vault"

    external_secret_manifest = "output.yaml"
    kubernetes_namespace     = "namespace"
  }

  assert {
    condition = nonsensitive(vault_kv_secret_v2.postgres_admin_credentials[0].data_json) == jsonencode({
      username = "root"
      password = "password"
      host     = "postgres.stackit.internal"
    })
    error_message = "Vault secret should contain the correct database credentials"
  }

  assert {
    condition = nonsensitive(vault_kv_secret_v2.postgres_user_credentials["lorem"].data_json) == jsonencode({
      username = "lorem"
      password = "password"
      host     = "postgres.stackit.internal"
    })
    error_message = "Vault secret should contain the correct user credentials"
  }

  assert {
    condition     = contains(output.secret_manager_secret_names, "postgres/root")
    error_message = "Secret names list should contain admin secret"
  }

  assert {
    condition     = contains(output.secret_manager_secret_names, "postgres/lorem")
    error_message = "Secret names list should contain lorem secret"
  }

  assert {
    condition     = output.users["root"].secret_path == "postgres/root"
    error_message = "users output should expose the default admin secret_path"
  }

  assert {
    condition     = output.users["lorem"].secret_path == "postgres/lorem"
    error_message = "users output should expose the default user secret_path"
  }

  assert {
    condition     = output.users["root"].user_id == stackit_postgresflex_user.admin.user_id
    error_message = "users output should expose the admin user_id"
  }

  assert {
    condition     = output.users["lorem"].user_id == stackit_postgresflex_user.user["lorem"].user_id
    error_message = "users output should expose the user_id of additional users"
  }

  assert {
    condition     = contains(yamldecode(local_file.external_secret_manifest[0].content).spec.data.*.secretKey, "root_user")
    error_message = "Manifest missing root_user"
  }

  assert {
    condition     = contains(yamldecode(local_file.external_secret_manifest[0].content).spec.data.*.secretKey, "lorem_user")
    error_message = "Manifest missing lorem_user"
  }

  assert {
    condition     = yamldecode(local_file.external_secret_manifest[0].content).spec.secretStoreRef.name == "secret-store"
    error_message = "Default secret store name should remain 'secret-store'"
  }

  # The manifest must already be formatted the way prettier would format it.
  assert {
    condition     = local_file.external_secret_manifest[0].content == <<-EOT
      ###
      # DO NOT EDIT MANUALLY
      # THIS FILE IS MANAGED BY TERRAFORM
      ###
      apiVersion: "external-secrets.io/v1"
      kind: "ExternalSecret"
      metadata:
        name: "database-credentials"
        namespace: "namespace"
      spec:
        data:
          - remoteRef:
              key: "postgres/root"
              property: "username"
            secretKey: "root_user"
          - remoteRef:
              key: "postgres/root"
              property: "password"
            secretKey: "root_password"
          - remoteRef:
              key: "postgres/lorem"
              property: "username"
            secretKey: "lorem_user"
          - remoteRef:
              key: "postgres/lorem"
              property: "password"
            secretKey: "lorem_password"
        refreshInterval: "15m"
        secretStoreRef:
          kind: "SecretStore"
          name: "secret-store"
    EOT
    error_message = "External secret manifest is not formatted as expected (prettier-compatible)"
  }
}

run "custom_external_secret_store" {
  command = apply

  variables {
    name = "test-custom-secret-store"

    admin_user = {
      name             = "root"
      password_version = 1
    }

    manage_user_password       = true
    secret_manager_instance_id = "mock-vault"

    external_secret_manifest   = "custom-secret-store.yaml"
    external_secret_store_name = "custom-secret-store"
    kubernetes_namespace       = "namespace"
  }

  assert {
    condition     = yamldecode(local_file.external_secret_manifest[0].content).spec.secretStoreRef.name == "custom-secret-store"
    error_message = "Manifest should use the configured secret store name"
  }
}

run "external_secret_manifest_missing" {
  command = plan

  variables {
    name                     = "fail-test"
    manage_user_password     = true
    external_secret_manifest = null
    kubernetes_namespace     = "namespace"
  }

  # We want to manage the secrets externally but forgot to specify the K8s manifest file path to glue things together
  expect_failures = [
    local_file.external_secret_manifest
  ]
}

run "external_secret_manifest_and_namespace_missing" {
  command = plan

  variables {
    name                     = "fail-test"
    manage_user_password     = true
    external_secret_manifest = null
    kubernetes_namespace     = null
  }

  # Both the manifest path and the namespace are missing
  expect_failures = [
    local_file.external_secret_manifest
  ]
}

run "disable_manifest_creation" {
  command = apply

  variables {
    name                       = "test-no-manifest"
    manage_user_password       = true
    secret_manager_instance_id = "mock-vault"
    enable_manifest_creation   = false
  }

  assert {
    condition     = length(local_file.external_secret_manifest) == 0
    error_message = "External Secret manifest should not be created when enable_manifest_creation is false"
  }

  assert {
    condition     = length(vault_kv_secret_v2.postgres_admin_credentials) == 1
    error_message = "Credentials should still be stored in Secrets Manager when enable_manifest_creation is false"
  }
}

run "config_map_manifest" {
  command = apply

  variables {
    database_names = ["foo", "bar"]
    additional_users = [
      { name = "lorem" },
      { name = "ipsum" }
    ]

    manage_user_password = false
    config_map_manifest  = "config.yaml"
    kubernetes_namespace = "namespace"
  }

  assert {
    condition     = yamldecode(split("\n---\n", local_file.config_map_manifest[0].content)[0]).metadata.name == "database-config-bar"
    error_message = "First ConfigMap should be for 'bar'"
  }

  assert {
    condition     = yamldecode(split("\n---\n", local_file.config_map_manifest[0].content)[1]).metadata.name == "database-config-foo"
    error_message = "Second ConfigMap should be for 'foo'"
  }
}

run "kubernetes_namespace_missing" {
  command = plan

  variables {
    name                     = "fail-test"
    manage_user_password     = true
    external_secret_manifest = "secret.yaml"
    config_map_manifest      = "config.yaml"
    kubernetes_namespace     = null
  }

  # Manifests are requested but kubernetes_namespace is missing
  expect_failures = [
    local_file.external_secret_manifest,
    local_file.config_map_manifest
  ]
}

run "custom_secret_manager_paths" {
  command = apply

  variables {
    name = "test-custom-paths"

    manage_user_password       = true
    secret_manager_instance_id = "mock-vault"

    kubernetes_namespace     = "namespace"
    external_secret_manifest = "custom-paths.yaml"

    admin_user = {
      name                = "root"
      secret_manager_path = "custom/root-admin"
    }
    additional_users = [
      {
        name                = "lorem"
        secret_manager_path = "custom/lorem-user"
      }
    ]
  }

  assert {
    condition     = contains(output.secret_manager_secret_names, "custom/root-admin")
    error_message = "Secret names list should contain the custom admin secret_manager_path"
  }

  assert {
    condition     = contains(output.secret_manager_secret_names, "custom/lorem-user")
    error_message = "Secret names list should contain the custom user secret_manager_path"
  }

  assert {
    condition     = output.users["root"].secret_path == "custom/root-admin"
    error_message = "users output should expose the custom admin secret_manager_path"
  }

  assert {
    condition     = output.users["lorem"].secret_path == "custom/lorem-user"
    error_message = "users output should expose the custom user secret_manager_path"
  }

  assert {
    condition     = output.secret_manager_mount == "mock-vault"
    error_message = "secret_manager_mount should match secret_manager_instance_id"
  }

  assert {
    condition     = output.instance_id == "aeac146a-97d6-4677-91eb-6ab5f8b0c202"
    error_message = "instance_id output should match the instance"
  }
}

