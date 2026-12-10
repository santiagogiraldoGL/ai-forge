---
title: "How editing works"
date: 2026-12-02
description: "From a CMS edit to a pull request."
---

Decap CMS talks to Gitea through its API. Saving an entry creates a commit on a branch, and the
editorial workflow turns that branch into a pull request that CI checks before it is merged.
