output "network_names" {
  description = "External Docker network names for Compose (external: true), keyed by role."
  value       = { for key, network in docker_network.forge : key => network.name }
}

output "volume_names" {
  description = "External Docker volume names for Compose (external: true), keyed by role."
  value       = { for key, volume in docker_volume.forge : key => volume.name }
}
