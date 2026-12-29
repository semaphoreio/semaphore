---
title: Hosted-agent egress IPs
description: Find Semaphore Cloud hosted-agent IP addresses and keep firewall allowlists up to date.
---

# Hosted-agent egress IPs

When jobs on Semaphore Cloud hosted agents connect to your services, they use a pool of outbound
(egress) IP addresses shared across Semaphore Cloud organizations. These addresses may change over
time.

## Published IP list {#published-ip-lists}

Use the [published list of individual IP addresses](https://github.com/renderedtext/snippets/blob/master/ips-S2.txt)
for your firewall allowlist. If your firewall requires CIDR notation, append `/32` to each IPv4
address to allow only that address.

## Keep your allowlist up to date {#keep-your-allowlist-up-to-date}

Semaphore has no dedicated subscription for egress IP changes. If your firewall depends on these
addresses, check the published list regularly and review changes before updating your allowlist.
To get your own alerts, schedule a check that compares the current list with the last version
you reviewed.

If you need a dedicated, static egress IP, you can configure outbound traffic on infrastructure
you control with [self-hosted agents](../using-semaphore/self-hosted).
