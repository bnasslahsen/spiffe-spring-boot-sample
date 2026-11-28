# CLAUDE.md

This repo is `spiffe-spring-boot-sample`: the demo workload for `spiffe-spring-boot-starter`, plus the
end-to-end scripts (`e2e/`) that deploy it to the cna-platform k3s VM (SPIRE and swa-agent) and to
GKE (SWA agentless). Build the starter first (`./mvnw install` in that repo), then `./mvnw verify` here.

## Code comment style

Every source file keeps comments to one line at most — no multi-line `/* */` blocks, no
multi-paragraph Javadoc. A Javadoc keeps only its one-line summary; drop `@param`/`@return`/extra
prose. Default to no comment at all; add a single line only when the WHY is non-obvious.
