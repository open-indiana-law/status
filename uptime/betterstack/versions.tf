terraform {
  required_version = ">= 1.5.0"

  required_providers {
    betterstack = {
      source  = "BetterStackHQ/betterstack"
      version = "2.1.0"
    }
  }
}

provider "betterstack" {
  # Read the token from BETTERSTACK_API_TOKEN. Do not set api_token in this
  # repo and do not commit a token.
  team_id = var.team_id
}

variable "team_id" {
  type        = string
  default     = null
  description = "Better Stack team id such as t123. Set it only for a global API token that can see more than one team. Leave it unset for a single-team Incidents token."
}
