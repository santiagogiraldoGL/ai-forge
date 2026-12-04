# The Docker host comes from the standard DOCKER_HOST environment variable
# unless var.docker_host is set. No credentials or tokens belong in this repo;
# for TLS hosts use DOCKER_CERT_PATH / the provider's environment support.
provider "docker" {
  host = var.docker_host
}
