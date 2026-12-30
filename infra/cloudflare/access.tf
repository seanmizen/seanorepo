# Cloudflare Access for the house panel admin (apps/house, REQ-HOUSE-007).
# Access signs Sean in before a request reaches the admin page or the admin
# API. house-be also checks the JWT that Access adds, with the AUD of this
# application.
#
# The kiosk and sensor routes (/api/house/dashboard, /readings, /pair,
# /public) are not in the application: the devices send a bearer token.

locals {
  # The only person who can use the house admin and the habit log.
  house_admin_email = "sean@seanmizen.com"
}

resource "cloudflare_zero_trust_access_policy" "house_admin" {
  account_id = local.account_id
  name       = "house admin: Sean only"
  decision   = "allow"
  include = [
    { email = { email = local.house_admin_email } },
  ]
  session_duration = "24h"
}

resource "cloudflare_zero_trust_access_application" "house_admin" {
  account_id       = local.account_id
  name             = "house admin (home.seanmizen.com)"
  type             = "self_hosted"
  session_duration = "24h"
  # A path covers the paths under it.
  destinations = [
    { type = "public", uri = "home.seanmizen.com/admin" },
    { type = "public", uri = "home.seanmizen.com/api/house/admin" },
  ]
  policies = [
    { id = cloudflare_zero_trust_access_policy.house_admin.id, precedence = 1 },
  ]
  app_launcher_visible = false
}

# house-be needs this value in HOUSE_ACCESS_AUD (apps/house/README.md).
output "house_admin_access_aud" {
  value = cloudflare_zero_trust_access_application.house_admin.aud
}

# Cloudflare Access for the habit log (apps/habits, REQ-HABITS-002). It covers
# all of habits.seanmizen.com, the page and the API. habits-be also checks
# the JWT, with the AUD of this application. The cron job habits-reminder
# does not go through the tunnel: it asks habits-be on the Docker network.
#
# The session is 30 days, so the home-screen app on the iPhone asks for a
# sign-in about once a month.
resource "cloudflare_zero_trust_access_policy" "habits" {
  account_id = local.account_id
  name       = "habits: Sean only"
  decision   = "allow"
  include = [
    { email = { email = local.house_admin_email } },
  ]
  session_duration = "720h"
}

resource "cloudflare_zero_trust_access_application" "habits" {
  account_id       = local.account_id
  name             = "habits (habits.seanmizen.com)"
  type             = "self_hosted"
  session_duration = "720h"
  destinations = [
    { type = "public", uri = "habits.seanmizen.com" },
  ]
  policies = [
    { id = cloudflare_zero_trust_access_policy.habits.id, precedence = 1 },
  ]
  app_launcher_visible = false
}

# habits-be needs this value in HABITS_ACCESS_AUD (apps/habits/README.md).
output "habits_access_aud" {
  value = cloudflare_zero_trust_access_application.habits.aud
}
