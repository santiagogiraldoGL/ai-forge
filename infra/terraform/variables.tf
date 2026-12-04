variable "docker_host" {
  description = "Docker daemon address. Leave null to use DOCKER_HOST or the provider default socket."
  type        = string
  default     = null
}

variable "app_network_internal" {
  description = "Make ai-forge-app internal (no outbound internet). Off by default so Wave 00 services can pull images and reach providers."
  type        = bool
  default     = false
}
