#!/bin/sh
# The build number (CFBundleVersion) for a build made now: the UTC time as
# YYMMDD.HHMM. scripts/archive.sh stamps release archives with it and
# scripts/test.sh the test builds, so the tests run against a build number of
# the shape testers get.
#
# Each part stays under 1,000,000: the Google Cast SDK turns CFBundleVersion
# into an integer, six digits a part, and aborts the app when a part is longer
# (TestFlight build 20261201.1635 crashed so near a Cast device;
# Tests/ReeltineeTests/CastBuildNumberTests.swift).
date -u +%y%m%d.%H%M
