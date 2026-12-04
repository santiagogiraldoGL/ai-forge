resource "docker_network" "forge" {
  for_each = local.network_names

  name     = each.value
  driver   = "bridge"
  internal = each.key == "app" ? var.app_network_internal : false

  dynamic "labels" {
    for_each = merge(local.managed_labels, { "ai-forge.network" = each.key })
    content {
      label = labels.key
      value = labels.value
    }
  }
}
