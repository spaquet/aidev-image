# packer/image.pkr.hcl
# This runs ONLY in GitHub Actions (daily-build.yml and hotfix-build.yml).
# You do not need Packer installed on your Mac.

packer {
  required_plugins {
    hcloud = {
      source  = "github.com/hetznercloud/hcloud"
      version = "~> 1"
    }
  }
}

variable "hcloud_token" {
  type      = string
  sensitive = true
  default   = env("HCLOUD_TOKEN")   # Set via GitHub Actions secret
}

variable "image_version" {
  type    = string
  default = "dev"
}

# Build for ARM64 (Hetzner CAX instances — best price/performance)
source "hcloud" "arm64" {
  token       = var.hcloud_token
  image       = "ubuntu-24.04"
  server_type = "cax11"        # Smallest ARM instance (2 vCPU, 4GB)
  location    = "fsn1"         # Falkenstein, Germany
  ssh_username = "root"

  snapshot_name = "aidev-sandbox-arm64-${var.image_version}"
  snapshot_labels = {
    name    = "aidev-sandbox"
    arch    = "arm64"
    version = var.image_version
    built   = timestamp()
  }
}

# Optional: build for x86 too (uncomment when needed)
source "hcloud" "x86" {
  token       = var.hcloud_token
  image       = "ubuntu-24.04"
  server_type = "cx22"         # Smallest x86 instance (2 vCPU, 4GB)
  location    = "fsn1"
  ssh_username = "root"

  snapshot_name = "aidev-sandbox-x86-${var.image_version}"
  snapshot_labels = {
    name    = "aidev-sandbox"
    arch    = "x86"
    version = var.image_version
    built   = timestamp()
  }
}

build {
  sources = [
    "source.hcloud.arm64",
    # "source.hcloud.x86",    # Uncomment when you need x86 support
  ]

  # Upload manifest, scripts, and config
  provisioner "file" {
    source      = "../image-manifest.yml"
    destination = "/build/image-manifest.yml"
  }

  provisioner "file" {
    source      = "../scripts/"
    destination = "/build/scripts/"
  }

  provisioner "file" {
    source      = "../config/"
    destination = "/build/config/"
  }

  # Make scripts executable
  provisioner "shell" {
    inline = ["chmod +x /build/scripts/*.sh"]
  }

  # Run each script (same scripts as Dockerfile)
  provisioner "shell" {
    scripts = [
      "../scripts/01-system-base.sh",
      "../scripts/02-hardening.sh",
      "../scripts/03-user-setup.sh",
      "../scripts/04-languages.sh",
      "../scripts/05-ai-tools.sh",
      "../scripts/06-dev-tools.sh",
      "../scripts/07-db-clients.sh",
      "../scripts/08-lsp-servers.sh",
      "../scripts/09-finalize.sh",
    ]
  }

  # Cleanup
  provisioner "shell" {
    inline = [
      "rm -rf /build",
      "cloud-init clean --logs",
      "rm -rf /var/lib/cloud/instances/*",
    ]
  }
}