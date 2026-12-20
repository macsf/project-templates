# Cloudflare and SEO

Applies when the public site sits behind Cloudflare. Skip it otherwise.

## robots.txt

- Purge `/robots.txt` in Cloudflare after every edit. A Cloudflare managed `robots.txt` can override the file in this repo, so check the live URL, not the source.
- Use "allow all except blocked bots". An allow-list blocked audit bots (SEO and uptime checkers) that the team later needed.

## Bots and probes

- Block webshell probes at the edge, for example `/adminer.php`, `/xx.php` and `cache.php?pass=`. None of these paths exist in this app.
- Bot Fight Mode cannot be bypassed by WAF skip rules on the free plan. This was true when it was last tried and has not been re-checked for the current plan, so test before relying on a skip rule.

## Evidence

- Trust the origin log over Cloudflare filters when deciding what hit the site. Read the app or container log on the host. Cloudflare filters show what Cloudflare decided, not what reached the app.

## Before launch

- Set a canonical URL and a sitemap, and confirm `robots.txt` on the live domain.
- Real hostnames, zone ids and API tokens stay out of this repo: keep them in the Cloudflare dashboard and in `.env.secrets`.
