# One import block for each resource, so a lost state can be rebuilt with
# one apply: delete terraform.tfstate, then run ./tofu apply. The plan
# shows only imports. infra/check-imports.sh fails when a resource has no
# block. See README.md.

import {
  to = cloudflare_zero_trust_tunnel_cloudflared.seanmizen_3
  id = "8e76a7e41317a164bf03bf360ba4ac38/0f63e5e3-ee1c-425a-9916-cd037524731d"
}

import {
  to = cloudflare_zone.carolinemizen_art
  id = "09fac9e16bdfa00d49c35fbe78f112e4"
}

import {
  to = cloudflare_dns_record.carolinemizen_art_autodiscover_cname
  id = "09fac9e16bdfa00d49c35fbe78f112e4/a202c20113764b27adcd73f81fbedec0"
}

import {
  to = cloudflare_dns_record.carolinemizen_art_apex_cname
  id = "09fac9e16bdfa00d49c35fbe78f112e4/701617ff0dcc629041a61f00326a1138"
}

import {
  to = cloudflare_dns_record.carolinemizen_art_email_cname
  id = "09fac9e16bdfa00d49c35fbe78f112e4/b3e623216186cd9ef1b08c1b140feffa"
}

import {
  to = cloudflare_dns_record.carolinemizen_art_lyncdiscover_cname
  id = "09fac9e16bdfa00d49c35fbe78f112e4/cb90b7a29e4b9a105ea4478de4fce532"
}

import {
  to = cloudflare_dns_record.carolinemizen_art_msoid_cname
  id = "09fac9e16bdfa00d49c35fbe78f112e4/31c432146d053bb33e19682e4f7cc1f8"
}

import {
  to = cloudflare_dns_record.carolinemizen_art_sip_cname
  id = "09fac9e16bdfa00d49c35fbe78f112e4/b22a8e156c4dbc6784e9941661e6f1f6"
}

import {
  to = cloudflare_dns_record.carolinemizen_art_www_cname
  id = "09fac9e16bdfa00d49c35fbe78f112e4/8c7098095b44e7fbb9171c9eb7542b22"
}

import {
  to = cloudflare_dns_record.carolinemizen_art_apex_mx
  id = "09fac9e16bdfa00d49c35fbe78f112e4/81e40bafe2b797318673d46396aba70d"
}

import {
  to = cloudflare_dns_record.carolinemizen_art_apex_txt
  id = "09fac9e16bdfa00d49c35fbe78f112e4/dc719a5c21b06d8ac16332cbe1e29ec2"
}

import {
  to = cloudflare_dns_record.carolinemizen_art_apex_txt_2
  id = "09fac9e16bdfa00d49c35fbe78f112e4/e5649154cc9444e3cf4beecd006bd0e5"
}

import {
  to = cloudflare_zone.handymanplumbersw18_com
  id = "c5581f2f89a86079189496a0da1b637e"
}

import {
  to = cloudflare_zone.seanmizen_com
  id = "428a9a9f5e22c95bc7e67faa7d5ab942"
}

import {
  to = cloudflare_zone_setting.seanmizen_com_browser_cache_ttl
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/browser_cache_ttl"
}

import {
  to = cloudflare_dns_record.seanmizen_com_hue_a
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/68e515e6e79851dcbe3c9380415d60a7"
}

import {
  to = cloudflare_dns_record.seanmizen_com_inside_cname
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/1a896b5abf903e334e65ec56a006df90"
}

import {
  to = cloudflare_dns_record.seanmizen_com_action_cname
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/5b3cca23ed9c324448beb6b27085ce49"
}

import {
  to = cloudflare_dns_record.seanmizen_com_autosam_cname
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/483889a392217cf6ab8d3db07d99946e"
}

import {
  to = cloudflare_dns_record.seanmizen_com_cous_cname
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/1a7bc02f7247eb066cbfeb28ea4c53da"
}

import {
  to = cloudflare_dns_record.seanmizen_com_voxel_cname
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/ad222b4342cb7f554ab007ecdbbb9938"
}

import {
  to = cloudflare_dns_record.seanmizen_com_planning_poker_cname
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/ac1bd8cf4ebc78c1da56950c3bc47127"
}

import {
  to = cloudflare_dns_record.seanmizen_com_apex_cname
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/ed22725d11359601f770db5b28a601b6"
}

import {
  to = cloudflare_dns_record.seanmizen_com_www_cname
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/3961337ad9edae4f2d28516048b0334c"
}

import {
  to = cloudflare_dns_record.seanmizen_com_apex_mx
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/1373005f48823d8d6ff9ab02d9f4472c"
}

import {
  to = cloudflare_dns_record.seanmizen_com_apex_mx_2
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/b4002caae3b8a4ccf9f1810ebc22f31c"
}

import {
  to = cloudflare_dns_record.seanmizen_com_apex_mx_3
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/cf2db273835264a13c6f60c90a806b56"
}

import {
  to = cloudflare_dns_record.seanmizen_com_apex_mx_4
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/b08118f7feb10918a46e418a667f0be8"
}

import {
  to = cloudflare_dns_record.seanmizen_com_apex_mx_5
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/e1f5448a584bedb8ad275256b474948e"
}

import {
  to = cloudflare_dns_record.seanmizen_com_google_domainkey_txt
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/3ca12ec1ca110f3f06c489e0b0ae7a66"
}

import {
  to = cloudflare_dns_record.seanmizen_com_apex_txt
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/6901768544a8e5fe95ddff62795ba117"
}

import {
  to = cloudflare_zone.seansconverter_com
  id = "bc66a0dc112f15ae7d5ae2b9d395168a"
}


# OpenTofu created these. The import blocks make a lost state rebuildable.
import {
  to = cloudflare_dns_record.seansconverter_com_apex_cname
  id = "bc66a0dc112f15ae7d5ae2b9d395168a/37cb979af22dec939787171387838b5a"
}

import {
  to = cloudflare_dns_record.seansconverter_com_www_cname
  id = "bc66a0dc112f15ae7d5ae2b9d395168a/182d5b326cc19610706ea946848c7f6f"
}

# Sean made this bucket in the dashboard (r2.tf). The first apply imports
# it. The ID is <account_id>/<bucket_name>/<jurisdiction>.
import {
  to = cloudflare_r2_bucket.crm
  id = "8e76a7e41317a164bf03bf360ba4ac38/crm/eu"
}

# Sean made this bucket in the dashboard (r2.tf). The first apply imports it.
import {
  to = cloudflare_r2_bucket.crm_demo
  id = "8e76a7e41317a164bf03bf360ba4ac38/crm-demo/eu"
}

import {
  to = cloudflare_dns_record.seanmizen_com_crm_cname
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/9acee00c5d6d76c22103a3efaeed6dc1"
}

import {
  to = cloudflare_dns_record.seanmizen_com_demo_crm_cname
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/965d8f8e9554b516dfa0d14db5802261"
}

import {
  to = cloudflare_dns_record.seanmizen_com_thirty_cname
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/c474c2e74e270af9eceaedf70b99ebad"
}

import {
  to = cloudflare_dns_record.seanmizen_com_timelapse_cname
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/e6e684abc33bb3937c9f65fc20b4824d"
}

# Written by infra/import-blocks.sh from the state after an apply.

import {
  to = cloudflare_dns_record.seanmizen_com_home_cname
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/5aca5b32f983bd0ecdec54bc11a1819b"
}

import {
  to = cloudflare_zero_trust_access_application.house_admin
  id = "accounts/8e76a7e41317a164bf03bf360ba4ac38/1059ef73-bcb9-413d-a800-069c2a7389bb"
}

import {
  to = cloudflare_zero_trust_access_policy.house_admin
  id = "8e76a7e41317a164bf03bf360ba4ac38/57b1e415-dc70-4c02-9561-28df9849d09c"
}

# Written by infra/import-blocks.sh from the state after an apply.

import {
  to = cloudflare_dns_record.seanmizen_com_habits_cname
  id = "428a9a9f5e22c95bc7e67faa7d5ab942/ae37d903d8696c43193b8132d5d8b885"
}
