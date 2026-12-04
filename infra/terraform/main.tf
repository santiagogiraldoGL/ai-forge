locals {
  managed_labels = {
    "ai-forge.managed-by" = "terraform"
    "ai-forge.project"    = "ai-forge"
  }

  # Names are frozen by docs/contracts/platform.md.
  network_names = {
    edge = "ai-forge-edge"
    app  = "ai-forge-app"
    exec = "ai-forge-exec"
  }

  volume_names = {
    projects = "ai-forge-projects"
    vault    = "ai-forge-vault"
    gitea    = "ai-forge-gitea"
    postgres = "ai-forge-postgres"
    grafana  = "ai-forge-grafana"
    loki     = "ai-forge-loki"
    dockhand = "ai-forge-dockhand"
  }
}
