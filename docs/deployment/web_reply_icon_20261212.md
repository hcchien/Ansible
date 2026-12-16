# Web reply icon — 2026-12-12

Status: deployed; `ansible-web-prod-00091-fug` serves 100% production traffic.

The reply icon called `icon('comment', 'icon')`, passing a CSS-like string as
its pixel size. Live Chrome measured the SVG at 300 × 300 px and the link at
318 px tall. Replace the argument with 20 and use the existing compact action
style, without the secondary-action pill border. Align the reply label and
retain a 40 px high click target, including on discovery cards.

Validation: all 47 existing Web test files passed; actual browser preview
measured SVG 20 × 20 px and reply link 68 × 40 px. Screenshot visually checked.
The renderer and stylesheet downloaded from production exactly matched the
local files before this edit. Deployment overlays only these two files on the
verified current production Web image. No Relay or data changes.

Constitution review: presentation-only; no identity, authorization, storage,
ranking, moderation, verification or federation behavior changes.

Release recipe: `scripts/release/reply-icon-20261212/`.

Base / rollback revision: `ansible-web-prod-00088-mex` (100% before deployment).
Base image: `sha256:c84159e987057adedc3bbd617dd7ad17ad637b992c06a26e591821d539296577`.
Build: `39320f00-18c1-49f1-ac03-1dd83c527479` (SUCCESS).
Image: `sha256:93e646a66db9d7a138794fbb96156ced928bc19368cd04d07848de99ccabfbff`.
Source: `gs://elix-498805_cloudbuild/source/1797042874.491446-7dc6e90228704ccabf4bb6989dff80f8.tgz`.

Candidate browser checks: home and discovery SVGs measure 20 × 20 px;
reply links are 40 px tall. Production Chrome check under the user's existing
signed-in session: all three visible home feed reply controls meet those same
dimensions, with no console errors. Screenshot confirms compact icons, aligned
labels and removal of the oversized pill. No replies were submitted.

Candidate tag removed; production remains 100% on the verified revision.
Temporary deployment credential copy removed.
