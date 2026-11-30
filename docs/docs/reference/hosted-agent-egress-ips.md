---
title: Hosted-agent egress IPs
description: Find Semaphore Cloud hosted-agent IP ranges and keep firewall allowlists up to date.
---

# Hosted-agent egress IPs

When jobs on Semaphore Cloud hosted agents connect to your services, they use a pool of outbound
(egress) IP addresses shared across Semaphore Cloud organizations. The addresses and ranges in
this pool may change over time.

## Published IP lists {#published-ip-lists}

Semaphore publishes the current addresses in two formats. Use the format your firewall or web
application firewall (WAF) accepts:

- [Grouped IP ranges in CIDR notation](https://github.com/renderedtext/snippets/blob/master/ips-classes-S2.txt)
- [Individual IP addresses](https://github.com/renderedtext/snippets/blob/master/ips-S2.txt)

## Keep your allowlist up to date {#keep-your-allowlist-up-to-date}

Semaphore has no dedicated subscription for egress IP changes. If your firewall depends on these
addresses, check the published list regularly and review changes before updating your allowlist.
To get your own alerts, schedule a check that compares the current list with the last version
you reviewed.

If you need a dedicated, static egress IP, you can configure outbound traffic on infrastructure
you control with [self-hosted agents](../using-semaphore/self-hosted).
