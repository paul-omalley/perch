---
title: Opening the Datadog workshop
tags: [workshop, apac]
date: 2026-12-01
aliases:
  - Workshop opener
status: draft
---

%% TODO: tighten the intro before Friday %%

> [!note] Housekeeping
> Remember to book the room and test the HDMI adaptor.

# Opening the workshop

> [!Script]
> Good morning everyone, and welcome to the session.
> Today we are going to build your first monitor together.

## Why this matters

Most teams find out about an outage from a customer, not from a dashboard. That is the problem we are here to fix. [pause]

We will use **three ideas** today: *signals*, *thresholds* and [[Alerting basics|alerts]]. See the [Datadog docs](https://docs.datadoghq.com/monitors/) for the full list. ![[monitor-screenshot.png]]

```dataview
TABLE file.mtime
FROM #workshop
```

- First, we create a metric monitor.
- Second, we set a warning and a critical threshold.
- [ ] Book the room for Friday

| Tier | Price |
| --- | --- |
| Free | Nothing |
| Pro | Something |

Pick a service you know well #workshop #apac [click] and follow along. [show slide 3]

### A short demo

Let me open the monitor page. Notice that the query preview updates as I type.[^1]

[^1]: Preview refreshes every few seconds.

1. Choose a metric.
2. Add the alert message.

> This is the line to remember: alerts should wake someone up only when it matters.

## Related

- [[Alerting basics]]
- [[Workshop checklist]]

## Wrap up

Thanks for coming along today. Next week we will look at dashboards.
