# Lab infra for the MySQL DDM post: app subnet (VM = "AI application"), private db subnet (HeatWave),
# NSGs app -> db only, Vault secret with agent_ai password, dynamic group + policy scoped to that secret.
# Always Free where possible: MySQL.Free, VM.Standard.A1.Flex / E2.1.Micro, DEFAULT vault, software key.

terraform {
  required_version = ">= 1.12.0"
  required_providers {
    oci    = { source = "oracle/oci", version = "~> 9.12" }
    random = { source = "hashicorp/random", version = "~> 3.6" }
    time   = { source = "hashicorp/time", version = "~> 0.12" }
  }
}

provider "oci" {
  region              = var.region
  config_file_profile = var.config_file_profile
}

variable "tenancy_ocid" {}
variable "compartment_id" {}
variable "compartment_name" { default = "ddm-lab" }
variable "region" { default = "sa-saopaulo-1" }
variable "config_file_profile" { default = "DEFAULT" }
variable "ssh_public_key_path" {}
variable "ssh_source_cidr" {} # your public IP /32, set by 10-deploy.sh (never committed)

variable "mysql_shape" { default = "MySQL.Free" }
# null = let OCI pick the default version (claim: 8.4.x is the default)
variable "mysql_version" {
  type    = string
  default = null
}

variable "vm_shape" { default = "VM.Standard.A1.Flex" }

data "oci_identity_availability_domains" "ads" { compartment_id = var.tenancy_ocid }
locals { ad = data.oci_identity_availability_domains.ads.availability_domains[0].name }

# ---------------- network ----------------
resource "oci_core_vcn" "lab" {
  compartment_id = var.compartment_id
  cidr_blocks    = ["10.0.0.0/16"]
  display_name   = "ddm-lab-vcn"
  dns_label      = "ddmlab"
}

resource "oci_core_internet_gateway" "igw" {
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "ddm-lab-igw"
}

resource "oci_core_route_table" "app" {
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "ddm-lab-app-rt"
  route_rules {
    destination       = "0.0.0.0/0"
    network_entity_id = oci_core_internet_gateway.igw.id
  }
}

# No ingress in security lists: NSGs carry all ingress rules (the VCN default list opens 22 to the world).
resource "oci_core_security_list" "egress_only" {
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "ddm-lab-egress-only"
  egress_security_rules {
    destination = "0.0.0.0/0"
    protocol    = "all"
  }
}

resource "oci_core_subnet" "app" {
  compartment_id    = var.compartment_id
  vcn_id            = oci_core_vcn.lab.id
  cidr_block        = "10.0.2.0/24" # matches 'agent_ai'@'10.0.2.%' in the post
  display_name      = "app"
  dns_label         = "app"
  route_table_id    = oci_core_route_table.app.id
  security_list_ids = [oci_core_security_list.egress_only.id]
}

resource "oci_core_subnet" "db" {
  compartment_id             = var.compartment_id
  vcn_id                     = oci_core_vcn.lab.id
  cidr_block                 = "10.0.3.0/24"
  display_name               = "db"
  dns_label                  = "db"
  prohibit_public_ip_on_vnic = true
  security_list_ids          = [oci_core_security_list.egress_only.id]
}

resource "oci_core_network_security_group" "app" {
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "app-nsg"
}

resource "oci_core_network_security_group_security_rule" "app_ssh" {
  network_security_group_id = oci_core_network_security_group.app.id
  direction                 = "INGRESS"
  protocol                  = "6"
  source_type               = "CIDR_BLOCK"
  source                    = var.ssh_source_cidr
  tcp_options {
    destination_port_range {
      min = 22
      max = 22
    }
  }
}

resource "oci_core_network_security_group_security_rule" "app_egress" {
  network_security_group_id = oci_core_network_security_group.app.id
  direction                 = "EGRESS"
  protocol                  = "all"
  destination_type          = "CIDR_BLOCK"
  destination               = "0.0.0.0/0"
}

# Used by 80-network.sh: the VM is moved to this NSG (SSH only, not app-nsg) to prove db-nsg refuses it.
resource "oci_core_network_security_group" "ssh_only" {
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "ssh-only-nsg"
}

resource "oci_core_network_security_group_security_rule" "ssh_only_ssh" {
  network_security_group_id = oci_core_network_security_group.ssh_only.id
  direction                 = "INGRESS"
  protocol                  = "6"
  source_type               = "CIDR_BLOCK"
  source                    = var.ssh_source_cidr
  tcp_options {
    destination_port_range {
      min = 22
      max = 22
    }
  }
}

resource "oci_core_network_security_group_security_rule" "ssh_only_egress" {
  network_security_group_id = oci_core_network_security_group.ssh_only.id
  direction                 = "EGRESS"
  protocol                  = "all"
  destination_type          = "CIDR_BLOCK"
  destination               = "0.0.0.0/0"
}

resource "oci_core_network_security_group" "db" {
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "db-nsg"
}

# Exactly the rule from the post
resource "oci_core_network_security_group_security_rule" "db_from_app" {
  network_security_group_id = oci_core_network_security_group.db.id
  direction                 = "INGRESS"
  protocol                  = "6" # TCP
  source_type               = "NETWORK_SECURITY_GROUP"
  source                    = oci_core_network_security_group.app.id

  tcp_options {
    destination_port_range {
      min = 3306
      max = 3306
    }
  }
}

# ---------------- MySQL HeatWave ----------------
resource "random_password" "admin" {
  length           = 20
  min_upper        = 2
  min_lower        = 2
  min_numeric      = 2
  min_special      = 2
  override_special = "#%+=_-"
}

# Mandatory when the DB system uses NSGs (not in the post). Without it CreateDbSystem ends FAILED with
# no lifecycle-details; OCI Audit shows CreateInternalVnic 404 by the mysql service.
# https://docs.oracle.com/en-us/iaas/mysql-database/doc/mandatory-policies-permissions.html
resource "oci_identity_policy" "mysql_nsg" {
  compartment_id = var.compartment_id
  name           = "ddm-lab-mysql-nsg"
  description    = "Lab: HeatWave DB systems may attach NSGs"
  statements = [
    "Allow any-user to {NETWORK_SECURITY_GROUP_UPDATE_MEMBERS} in compartment ${var.compartment_name} where all {request.principal.type='mysqldbsystem', request.resource.compartment.id='${var.compartment_id}'}",
    "Allow any-user to {VNIC_CREATE, VNIC_UPDATE, VNIC_ASSOCIATE_NETWORK_SECURITY_GROUP, VNIC_DISASSOCIATE_NETWORK_SECURITY_GROUP} in compartment ${var.compartment_name} where all {request.principal.type='mysqldbsystem', request.resource.compartment.id='${var.compartment_id}'}",
  ]
}

resource "time_sleep" "mysql_nsg_policy" {
  depends_on      = [oci_identity_policy.mysql_nsg]
  create_duration = "120s"
}

resource "oci_mysql_mysql_db_system" "support" {
  depends_on = [time_sleep.mysql_nsg_policy]

  compartment_id      = var.compartment_id
  availability_domain = local.ad
  display_name        = "ddm-lab-support"
  shape_name          = var.mysql_shape
  subnet_id           = oci_core_subnet.db.id
  nsg_ids             = [oci_core_network_security_group.db.id]
  mysql_version       = var.mysql_version

  admin_username = "admin"
  admin_password = random_password.admin.result

  # Free shape: storage/HA are fixed by the service, only set them on paid shapes
  data_storage_size_in_gb = var.mysql_shape == "MySQL.Free" ? null : 50
  is_highly_available     = var.mysql_shape == "MySQL.Free" ? null : false

  # No backup_policy: "Cannot specify backup policy with 'CreateDbSystem' operation for an Always Free DB system."
  dynamic "deletion_policy" {
    for_each = var.mysql_shape == "MySQL.Free" ? [] : [1]
    content {
      automatic_backup_retention = "DELETE"
      final_backup               = "SKIP_FINAL_BACKUP"
      is_delete_protected        = false
    }
  }
}

# ---------------- "AI application" VM ----------------
data "oci_core_images" "ol9" {
  compartment_id           = var.compartment_id
  operating_system         = "Oracle Linux"
  operating_system_version = "9"
  shape                    = var.vm_shape
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"
}

resource "oci_core_instance" "app" {
  compartment_id      = var.compartment_id
  availability_domain = local.ad
  display_name        = "ddm-lab-app"
  shape               = var.vm_shape

  dynamic "shape_config" {
    for_each = endswith(var.vm_shape, "Flex") ? [1] : []
    content {
      ocpus         = 1
      memory_in_gbs = 6
    }
  }

  source_details {
    source_type = "image"
    source_id   = data.oci_core_images.ol9.images[0].id
  }

  create_vnic_details {
    subnet_id        = oci_core_subnet.app.id
    assign_public_ip = true
    nsg_ids          = [oci_core_network_security_group.app.id]
  }

  metadata = {
    ssh_authorized_keys = file(var.ssh_public_key_path)
    user_data = base64encode(<<-EOT
      #!/bin/bash
      dnf install -y mysql python3-pip openssl >/var/log/ddm-setup.log 2>&1
      sudo -u opc pip3 install --user mysql-connector-python oci >>/var/log/ddm-setup.log 2>&1
      touch /var/log/ddm-setup.done
    EOT
    )
  }
}

# ---------------- Vault secret for agent_ai ----------------
resource "random_password" "agent" {
  length           = 20
  min_upper        = 2
  min_lower        = 2
  min_numeric      = 2
  min_special      = 2
  override_special = "#%+=_-"
}

resource "oci_kms_vault" "lab" {
  compartment_id = var.compartment_id
  display_name   = "ddm-lab-vault"
  vault_type     = "DEFAULT"
}

resource "oci_kms_key" "lab" {
  compartment_id      = var.compartment_id
  display_name        = "ddm-lab-key"
  management_endpoint = oci_kms_vault.lab.management_endpoint
  protection_mode     = "SOFTWARE"
  key_shape {
    algorithm = "AES"
    length    = 32
  }
}

resource "oci_vault_secret" "agent" {
  compartment_id = var.compartment_id
  vault_id       = oci_kms_vault.lab.id
  key_id         = oci_kms_key.lab.id
  secret_name    = "ddm-lab-agent-ai-${substr(md5(oci_kms_vault.lab.id), 0, 6)}"
  secret_content {
    content_type = "BASE64"
    content      = base64encode(random_password.agent.result)
  }
}

# Decoy secret: the scoped policy must NOT allow reading it
resource "oci_vault_secret" "decoy" {
  compartment_id = var.compartment_id
  vault_id       = oci_kms_vault.lab.id
  key_id         = oci_kms_key.lab.id
  secret_name    = "ddm-lab-decoy-${substr(md5(oci_kms_vault.lab.id), 0, 6)}"
  secret_content {
    content_type = "BASE64"
    content      = base64encode("decoy")
  }
}

resource "oci_identity_dynamic_group" "agent" {
  compartment_id = var.tenancy_ocid
  name           = "ddm-lab-agent-dg"
  description    = "Lab: app instances that run the AI agent"
  matching_rule  = "ALL {instance.id = '${oci_core_instance.app.id}'}"
}

# Exactly the post's statement shape
resource "oci_identity_policy" "agent" {
  compartment_id = var.compartment_id
  name           = "ddm-lab-agent-secret"
  description    = "Lab: agent reads only its DB secret"
  statements = [
    "allow dynamic-group ${oci_identity_dynamic_group.agent.name} to read secret-bundles in compartment ${var.compartment_name} where target.secret.id = '${oci_vault_secret.agent.id}'",
  ]
}

# ---------------- outputs ----------------
output "vm_public_ip" { value = oci_core_instance.app.public_ip }
output "vm_private_ip" { value = oci_core_instance.app.private_ip }
output "ssh_only_nsg_id" { value = oci_core_network_security_group.ssh_only.id }
output "app_nsg_id" { value = oci_core_network_security_group.app.id }
output "instance_id" { value = oci_core_instance.app.id }
output "db_private_ip" { value = oci_mysql_mysql_db_system.support.ip_address }
output "db_id" { value = oci_mysql_mysql_db_system.support.id }
output "mysql_version_assigned" { value = oci_mysql_mysql_db_system.support.mysql_version }
output "agent_secret_id" { value = oci_vault_secret.agent.id }
output "decoy_secret_id" { value = oci_vault_secret.decoy.id }
output "admin_password" {
  value     = random_password.admin.result
  sensitive = true
}
output "agent_password" {
  value     = random_password.agent.result
  sensitive = true
}
