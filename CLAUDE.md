# CLAUDE.md

This repo is `spiffe-spring-boot-sample`: the demo workload for `spiffe-spring-boot-starter`, plus the
end-to-end scripts (`e2e/`) that deploy it to the cna-platform k3s VM, next to a SPIRE agent and a swa-agent,
both reached over the SPIFFE Workload API. Build the starter first (`./mvnw install` in that repo), then `./mvnw verify` here.

## Coding conventions

Same as the starter (which follows github.com/spiffe/java-spiffe): 4-space indent, `} catch`/`} else` on the
closing-brace line, non-JDK imports, a blank line, `javax.*`/`java.*`, a blank line, static imports.
Package `io.spiffe.springboot.demo`; groupId `io.github.bnasslahsen`.

## Code comment style

Public and protected API carries full Javadoc, as in java-spiffe: a summary sentence, an optional `<p>`
paragraph, `@param`/`@return`/`@throws`. Everything else (`//` comments, Javadoc on package-private and
private members) stays at one line at most. Default to no comment at all; add a single line only when the WHY
is non-obvious.
