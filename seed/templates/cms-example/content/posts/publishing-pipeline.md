---
title: "How publishing works"
date: 2026-12-03
description: "From a merge to the live site."
---

Merging to `main` triggers the deploy workflow. It asks Dockhand to redeploy the `cms-example`
stack, which rebuilds the site and serves it behind Traefik at `cms.forge.localhost`.
