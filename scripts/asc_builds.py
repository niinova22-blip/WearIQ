#!/usr/bin/env python3
"""Prints the app's latest builds and their processing state on App Store Connect.

Usage: asc_builds.py <app_id>
Environment: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH (path to the .p8 file).
"""
import sys

from asc_signing import call, try_call

app_id = sys.argv[1]
# Uploads can be pending or rejected before there is a build in TestFlight.
# Keep the original builds query usable when the role cannot read uploads.
uploads = try_call("GET", f"/apps/{app_id}/buildUploads?sort=-uploadedDate&limit=100"
                   "&fields[buildUploads]=cfBundleShortVersionString,cfBundleVersion,state,uploadedDate")
# Apple sorts incomplete placeholders with a null date ahead of real uploads.
received = [u for u in (uploads or {}).get("data", []) if u["attributes"].get("uploadedDate")]
for upload in received[:3]:
    attrs = upload["attributes"]
    state = attrs.get("state") or {}
    if isinstance(state, str):
        state = {"state": state}
    print(f"build {attrs.get('cfBundleVersion')}: upload {state.get('state')}, "
          f"version {attrs.get('cfBundleShortVersionString')}, uploaded {attrs.get('uploadedDate')}")
    for issue in state.get("errors") or []:
        print(f"Upload error {issue.get('code')}: {issue.get('description')}")

builds = call("GET", f"/builds?filter[app]={app_id}&sort=-uploadedDate&limit=5"
                     "&fields[builds]=version,uploadedDate,processingState,expired,usesNonExemptEncryption")
for b in builds.get("data", []):
    a = b["attributes"]
    print(f"build {a['version']}: {a['processingState']}, uploaded {a['uploadedDate']}, "
          f"expired={a['expired']}, nonExemptEncryption={a.get('usesNonExemptEncryption')}")

if builds.get("data"):
    latest = builds["data"][0]
    details = try_call("GET", "/builds/" + latest["id"] + "/buildBetaDetail")
    if details and details.get("data"):
        beta = details["data"]["attributes"]
        print(f"build {latest['attributes']['version']}: internal {beta.get('internalBuildState')}, "
              f"external {beta.get('externalBuildState')}")
