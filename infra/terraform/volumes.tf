resource "docker_volume" "forge" {
  for_each = local.volume_names

  name = each.value

  dynamic "labels" {
    for_each = merge(local.managed_labels, { "ai-forge.volume" = each.key })
    content {
      label = labels.key
      value = labels.value
    }
  }
}
