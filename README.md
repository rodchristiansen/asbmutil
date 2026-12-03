# ASBMUtil

A swift app and `asbmutil` cli for [Apple School & Business Manager API](https://developer.apple.com/documentation/apple-school-and-business-manager-api)

Get devices info, assign/unassign MDM servers, and resolve device-to-server assignments across your fleet.

![ASBMUtil dashboard](https://github.com/rodchristiansen/asbmutil/raw/main/resources/dashboard.png?raw=true)

![ASBMUtil app interface](https://github.com/rodchristiansen/asbmutil/raw/main/resources/main.png?raw=true)

## Features

* Pure Swift 6 binary, no external runtime dependencies
* Secure and store credentials in macOS Keychain
* Multiple profile support for managing different AxM instances
* Automatic OAuth 2 client‑assertion handling
* Paginated device fetch for large inventories
* Bulk operations with CSV support or directly in the GUI app
* StrictConcurrency enabled
* Bulk device-to-server resolution via server-side device listing (4-5 API calls regardless of fleet size)
* Bulk AppleCare enrichment for whole fleets via `list-devices --include-applecare` (two-pass fan-out, no CSV required)
* **NEW**: Activation Lock state via `activation-lock` — whether each device is locked, and whether it is an MDM lock (bypass code escrowed) or a user lock (needs the owner)
* **NEW (API 1.6 School / 2.3 Business)**: Headless device management service migration — `assign --migration-deadline` schedules a no-erase MDM migration with a deadline, `update-migration-deadline` moves it, `cancel-migration` stops it, and `migration-status` reads each device's `isMdmMigrationCapable` / `mdmMigrationStatus` / `mdmMigrationDeadlineDateTime`
* **NEW (API 2.4, Apple Business Manager only)**: `release-devices` removes devices from the organization
* **NEW (Apple Business Manager only)**: Blueprints via `blueprints` — list, create, update and delete blueprints, and link or unlink their apps, configurations, packages, devices, users and user groups
* **NEW (API 2.8, Apple Business Manager only)**: Webhooks via `webhooks` — create, list, update and delete the webhooks Apple calls when a device's attributes, migration details, assigned server or AppleCare coverage change, send test pings, and list or resend deliveries
* **NEW (API 2.8, Apple Business Manager only)**: Webhooks via `webhooks` and the app's Webhooks view — create, edit, enable or disable, ping and delete webhooks, browse each one's deliveries and redeliver failed ones
* **NEW (API 2.0, Apple Business Manager only)**: Organization audit events via `audit-events` — query device/server moves and other org changes by time range and type (e.g. migration verification via `DEVICE_ASSIGNED_TO_SERVER`), in the CLI and the app's Audit Events view
* **NEW (API 1.5)**: MAC addresses support multiple values (array format) for devices with multiple network interfaces
* **NEW (API 1.4)**: Wi-Fi, Bluetooth, and built-in Ethernet MAC addresses for macOS
* **NEW (API 1.3)**: AppleCare coverage lookup for devices (single-serial via `get-devices-info`, whole-fleet via `list-devices --include-applecare`)
* **NEW (API 1.2)**: Wi-Fi and Bluetooth MAC addresses for iOS, iPadOS, tvOS, and visionOS

![ASBMUtil bulk reassignment interface](https://github.com/rodchristiansen/asbmutil/raw/main/resources/bulk.png?raw=true)

## Quick setup

### Build

```bash
git clone https://github.com/rodchristiansen/asbmutil.git
cd asbmutil
swift build -c release
```

Binary: `.build/release/asbmutil`

### Build with Makefile

The included Makefile provides easy targets for building, signing, notarizing, and installing:

```bash
# Build, sign, notarize, and install to /usr/local/bin in one command
make release

# Individual steps
make build          # Build release binary
make sign           # Build and sign
make notarize       # Build, sign, and notarize
make install        # Complete process and install to /usr/local/bin
make clean          # Remove build artifacts
make help           # Show all available targets
```

**First-time setup for code signing and notarization:**

1. Copy the environment template:
```bash
cp .env.example .env
```

2. Edit `.env` and fill in your Apple Developer credentials:
```bash
# Find your signing identity
security find-identity -v -p codesigning

# Then edit .env with your values:
# APPLE_SIGNING_IDENTITY="Developer ID Application: Your Name (TEAM123456)"
# APPLE_TEAM_ID=TEAM123456
# APPLE_NOTARY_PROFILE=notarization_credentials
```

3. Set up notarization credentials:
```bash
# Show setup instructions
make setup-notary

# Then follow the instructions to store your credentials
xcrun notarytool store-credentials notarization_credentials \
  --apple-id YOUR_APPLE_ID \
  --team-id YOUR_TEAM_ID
```

**Alternative:** You can also provide credentials via command line without using `.env`:
```bash
make release \
  SIGNING_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
  TEAM_ID=TEAMID \
  NOTARY_PROFILE=your-profile-name
```

### Save your Credentials to Keychain

```bash
cd .build/release/
./asbmutil config set \
  --client-id  SCHOOLAPI.27f3a3b2-801f-4e0b-a23e-e526faaee089 \
  --key-id     c12e9107-5d5e-421c-969c-7196b59bde98 \
  --pem-path   ~/Downloads/axm_private_key.pem
```

### Multiple Profile Support

For organizations managing multiple ABM instances, you can create named profiles:

```bash
# Set up credentials for school district
./asbmutil config set \
  --profile "school-unit-2" \
  --client-id  SCHOOLAPI.27f3a3b2-801f-4e0b-a23e-e526faaee089 \
  --key-id     c12e9107-5d5e-421c-969c-7196b59bde98 \
  --pem-path   ~/Downloads/school_private_key.pem

# Set up credentials for business division
./asbmutil config set \
  --profile "business-unit-3" \
  --client-id  BUSINESSAPI.84c7b9e1-402a-4f1c-b56d-f839e77abc12 \
  --key-id     a89f6254-2c1e-481b-856c-4297f66cda87 \
  --pem-path   ~/Downloads/business_private_key.pem

# List all profiles
./asbmutil config list-profiles

# Switch current active profile
./asbmutil config set-profile "business-unit-3"

# Show current profile
./asbmutil config show-profile
```

![ASBMUtil profiles](https://github.com/rodchristiansen/asbmutil/raw/main/resources/profiles.png?raw=true))

## Commands

```bash
# Profile Management
./asbmutil config list-profiles              # List all credential profiles
./asbmutil config set-profile "profile-name" # Set current active profile
./asbmutil config show-profile               # Show current active profile

# Device Operations (using current profile)
./asbmutil list-devices
./asbmutil list-devices --devices-per-page 200
./asbmutil list-devices --total-limit 50
./asbmutil list-devices --total-limit 1000 --devices-per-page 100
./asbmutil list-devices --show-pagination
./asbmutil list-devices --include-applecare                            # Enrich every device with AppleCare coverage (4 parallel)
./asbmutil list-devices --include-applecare --applecare-concurrency 2  # Lower concurrency for flakier networks
./asbmutil list-devices --include-applecare --no-applecare-retry       # Skip the sequential second-pass retry
./asbmutil list-devices --resume                                       # Resumable pull for large fleets; survives mid-run failures

# Device Operations (using specific profile)
./asbmutil list-devices --profile "school-district-2"
./asbmutil assign --serials P8R2K47NF5X9 --mdm "Intune" --profile "business-unit-2"

# MDM Server Operations
./asbmutil list-mdm-servers
./asbmutil list-devices-servers --mdm "MicroMDM"         # Devices assigned to a named MDM server
./asbmutil list-devices-servers --server-id A47B2E83F9  # Devices assigned to a server by ID
./asbmutil list-devices-servers --all                    # Devices for all MDM servers
./asbmutil list-devices-servers --serials P8R2K47NF5X9,Q7M5V83WH4L2  # Look up MDM for specific devices
./asbmutil list-devices-servers --csv-file devices.csv  # Look up MDM from CSV

# Get Device Info (device attributes + AppleCare + assigned MDM)
./asbmutil get-devices-info --serials P8R2K47NF5X9
./asbmutil get-devices-info --serials P8R2K47NF5X9,Q7M5V83WH4L2
./asbmutil get-devices-info --csv-file devices.csv
./asbmutil get-devices-info --mdm --serials P8R2K47NF5X9  # MDM info only

# Credential Management
./asbmutil config show                           # Show current profile credentials
./asbmutil config show --profile "profile-name"  # Show specific profile
./asbmutil config clear                          # Clear all profiles
./asbmutil config clear --profile "profile-name" # Clear specific profile

# Assignment Operations
./asbmutil assign --serials P8R2K47NF5X9,Q7M5V83WH4L2 --mdm "Intune"
./asbmutil assign --csv-file devices.csv --mdm "Intune"
./asbmutil assign --csv-file devices.csv --mdm "Intune" --skip-verify   # Submit as-is, no pre-flight 404 check
./asbmutil assign --serials P8R2K47NF5X9 --mdm "Intune" --confirm       # Poll to completion and verify it landed
./asbmutil unassign --serials P8R2K47NF5X9,Q7M5V83WH4L2 --mdm "MicroMDM"
./asbmutil unassign --csv-file devices.csv --mdm "MicroMDM"

# Activity Status
./asbmutil batch-status 361c8b76-55c6-4d07-9c1a-2ea9755c34e3

# Device Management Service Migration (API 1.6 School / 2.3 Business)
./asbmutil assign --csv-file devices.csv --mdm "Intune" --migration-deadline 2026-10-01T17:00:00Z            # Schedule a no-erase migration
./asbmutil assign --csv-file devices.csv --mdm "Intune" --migration-deadline 2026-10-01T17:00:00Z --confirm  # ...and verify each device reports it
./asbmutil update-migration-deadline --csv-file devices.csv --deadline 2026-09-15T17:00:00Z                 # Move the deadline
./asbmutil update-migration-deadline --serials P8R2K47NF5X9 --deadline 2026-01-01T00:00:00Z --allow-past    # Force the migration now
./asbmutil cancel-migration --serials P8R2K47NF5X9,Q7M5V83WH4L2
./asbmutil migration-status --csv-file devices.csv

# Release Devices (API 2.4, Apple Business Manager only; irreversible)
./asbmutil release-devices --serials P8R2K47NF5X9 --yes
./asbmutil release-devices --csv-file retired.csv --yes --confirm
```

### Device management service migration (API 1.6 School / 2.3 Business)

Apple's 2026-08-12 release lets you change a device's device management service without erasing it, with a deadline the device enforces on its own: the user is prompted, can defer until the deadline, and is then migrated. Until now this could only be scheduled in the web UI; the same `orgDeviceActivities` endpoint now takes three more activity types, so it runs headlessly here.

`assign --migration-deadline <ISO 8601 UTC>` submits `ASSIGN_DEVICES_WITH_MDM_MIGRATION_DEADLINE` instead of a plain `ASSIGN_DEVICES`. The deadline must be in the future and no more than 90 days out; the tool rejects anything else before calling Apple. Pre-flight verification and `--confirm` work the same way as a plain assign, except that confirmation re-reads each device's migration fields and expects a pending migration (`REQUESTED` or `STARTED`) with the submitted deadline.

```bash
./asbmutil assign --csv-file devices.csv --mdm "Intune" --migration-deadline 2026-10-01T17:00:00Z --confirm
```

`update-migration-deadline` takes the same serial inputs and a `--deadline`. An earlier deadline is honored immediately; a past one forces the migration now with no option to delay, which is why it needs `--allow-past`. `cancel-migration` stops an in-progress migration. For both, a serial with no migration pending is reported as a failure in Apple's activity log rather than rejected up front, so use `--confirm` (or `batch-status`) when it matters.

```bash
./asbmutil cancel-migration --csv-file devices.csv --confirm
```

`migration-status` reads `GET /v1/orgDevices/{serial}` for each serial and prints `isMdmMigrationCapable`, `mdmMigrationStatus` (`REQUESTED`, `STARTED`, `SUCCESS`, `FAILED`), `mdmMigrationDeadlineDateTime`, plus the assignment status and service ID. The same three fields also appear on every device in `list-devices` and `get-devices-info`, and in the app's device detail and exports.

The app has the same operations. The Assignments section and the multi-select inspector offer Migrate, Update Deadline and Cancel Migration alongside Assign and Unassign, with a date picker that shows the exact UTC timestamp being sent and refuses past or over-90-day deadlines. A device's detail view offers Migrate by Deadline when Apple reports it eligible, and Update Deadline / Cancel Migration when a migration is pending. The Devices table gains a sortable Migration column and a Migration filter (status, or Eligible / Not eligible), which is the quickest way to find `FAILED` and `REQUESTED` stragglers across a fleet.

```bash
./asbmutil migration-status --csv-file devices.csv
```

> **Rollout note.** Apple's changelog lists this under Apple School Manager API 1.6 and Apple Business API 2.3, both dated 2026-08-12. Live-verified on 2026-09-02 against a School Manager tenant: the three device fields are served and `CANCEL_MDM_MIGRATION` was accepted and completed, even though parts of Apple's School documentation still carry the 1.5 banner. If a tenant has not received the release yet, the new activity types come back as a 4xx; the tool explains that instead of leaving a bare HTTP error, and `migration-status` reports when no device returned any migration field.

### Activation Lock

`activation-lock` reads `/v1/orgDevices/{serial}/activationLockStatus` for each serial and reports `enabled`, `disabled` or `unknown`, with `lockType` naming the kind of lock: `MDM`, for which a bypass code is escrowed so clearing it does not need the owner, or `USER`, which does. Apple serves this one device per request and fails the read with a server error for a device reporting an internal-only lock state; that is reported as `unknown`, never as `disabled`. The command only reports state — it never reads a bypass code, and neither Apple service exposes a way to clear a lock.

```bash
./asbmutil activation-lock --serials SERIAL1,SERIAL2
```

### Release devices (API 2.4, Apple Business Manager only)

`release-devices` submits `RELEASE_DEVICES`, which removes devices from the organization permanently: enrollment assignments are removed, devices are unenrolled from the built-in device management service and dropped from Blueprints. It requires `--yes`, runs the same pre-flight serial verification as `assign`, and with `--confirm` re-reads each serial afterwards, treating an HTTP 404 or a set `releasedFromOrgDateTime` as released. The Apple School Manager API does not offer this activity (the School host rejects it with 409 `ENTITY_ERROR.ATTRIBUTE.TYPE`), so the command refuses to run against a School Manager credential. In the app, Release appears as an operation only when the active profile is a Business Manager credential, and requires ticking an acknowledgement before the button enables.

```bash
./asbmutil release-devices --csv-file retired.csv --yes --confirm
```

### Audit Events (API 2.0)

`audit-events` queries the organization audit log over a time range. `--start` and `--end` are required ISO8601 UTC timestamps; results are emitted as a flattened JSON array (device serial and target server are pulled out of the matching event data) on stdout, with a count on stderr. Apple accepts only one `--type`, `--subject-id`, and `--actor-id` per query.

> **Apple Business Manager only.** Audit Events is part of the Apple Business API (2.0+). The Apple School Manager API (1.x) does not expose this endpoint, so running `audit-events` against a School Manager credential fails fast with a clear message instead of the server's raw 404 `PATH_ERROR`.

The primary use is migration verification: after reassigning devices, confirm each move actually landed by pulling `DEVICE_ASSIGNED_TO_SERVER` events for the window.

```bash
./asbmutil audit-events --start 2026-06-01T00:00:00Z --end 2026-06-14T23:59:59Z
```

```bash
./asbmutil audit-events --start 2026-06-01T00:00:00Z --end 2026-06-14T23:59:59Z --type DEVICE_ASSIGNED_TO_SERVER
```

```bash
./asbmutil audit-events --start 2026-06-01T00:00:00Z --end 2026-06-14T23:59:59Z --subject-id P8R2K47NF5X9
```

### Webhooks (API 2.8, Apple Business Manager only)

`webhooks` manages the webhooks Apple calls when something about a device changes. A webhook subscribes to one or more event types: `ORG_DEVICE_ATTRIBUTE_CHANGED`, `ORG_DEVICE_ATTRIBUTE_MIGRATION_DETAILS_CHANGED`, `ORG_DEVICE_RELATIONSHIP_ASSIGNED_SERVER_CHANGED` and `ORG_DEVICE_RELATIONSHIP_WARRANTY_CHANGED`. Every subcommand prints JSON on stdout. Webhooks are part of the Apple Business API (2.8+); the School Manager API has no such endpoint, so the command refuses to run against a School Manager credential.

Create a webhook with a name, an HTTPS URL, the events it receives and a shared secret. Apple never returns the secret. To keep it out of shell history, pass it with `--secret-file`, where `-` reads stdin; `--secret` also works and is redacted from the log. Add `--disabled` to create it switched off.

```bash
./asbmutil webhooks create --name "Inventory sync" --url https://hooks.example.com/abm --events ORG_DEVICE_RELATIONSHIP_ASSIGNED_SERVER_CHANGED,ORG_DEVICE_ATTRIBUTE_CHANGED --secret-file secret.txt
```

List the organization's webhooks, or show one by ID.

```bash
./asbmutil webhooks list
```

```bash
./asbmutil webhooks get WEBHOOK_ID
```

`update` sends only the attributes you pass; Apple keeps the rest. `--events` replaces the whole list. `--enable` and `--disable` switch the webhook on or off.

```bash
./asbmutil webhooks update WEBHOOK_ID --disable
```

```bash
./asbmutil webhooks update WEBHOOK_ID --events ORG_DEVICE_RELATIONSHIP_WARRANTY_CHANGED --secret-file new-secret.txt
```

`ping` sends a test event to the webhook URL. The ping shows up as a delivery whose event has `isPingEvent` set.

```bash
./asbmutil webhooks ping WEBHOOK_ID
```

`deliveries` lists the attempts Apple made for a webhook, with the state (`SUCCEEDED`, `FAILED` or `PENDING`), the HTTP status and body your endpoint returned, and any error. Filter by `--state`, and by creation time with `--since` and `--before` (ISO 8601 UTC). `--include-event` adds each delivery's event type and payload.

```bash
./asbmutil webhooks deliveries WEBHOOK_ID --state FAILED --since 2026-11-01T00:00:00Z --include-event
```

`redeliver` resends a delivery by its delivery ID; Apple records the resend as a new delivery with `redelivery` set.

```bash
./asbmutil webhooks redeliver DELIVERY_ID
```

`delete` removes a webhook permanently and needs `--yes`.

```bash
./asbmutil webhooks delete WEBHOOK_ID --yes
```

### Blueprints (Apple Business Manager only)

`blueprints` manages blueprints: named sets of apps, configurations and packages that Apple Business Manager applies to the devices, users and user groups a blueprint links. Every subcommand prints JSON on stdout. Blueprints are part of the Apple Business API, so the command refuses to run against a School Manager credential. Relationship names are `apps`, `configurations`, `packages`, `orgDevices` (device serial numbers), `users` and `userGroups`.

List the organization's blueprints. `--include` adds the linked IDs for the relationships named, and `--relationship-limit` caps how many come back for each.

```bash
./asbmutil blueprints list --include apps,orgDevices
```

```bash
./asbmutil blueprints get BLUEPRINT_ID --include users,userGroups
```

Create a blueprint with a name, an optional description and, optionally, its first links.

```bash
./asbmutil blueprints create --name "Front desk iPads" --description "Kiosk apps and settings" --apps APP_ID1,APP_ID2 --devices SERIAL1,SERIAL2
```

`update` renames a blueprint or changes its description. A relationship option (`--apps`, `--configurations`, `--packages`, `--devices`, `--users`, `--user-groups`) replaces that relationship's links with exactly the IDs given.

```bash
./asbmutil blueprints update BLUEPRINT_ID --name "Front desk iPads (2027)"
```

`links` lists every ID a blueprint links for one relationship, following pagination.

```bash
./asbmutil blueprints links BLUEPRINT_ID orgDevices
```

`link` adds to a relationship without replacing it, and `unlink` removes from it and needs `--yes`. IDs come as arguments, `--ids` with a comma-separated list, or `--file` with one ID per line or in the first CSV column, where `-` reads stdin. Lists longer than 1,000 are sent in chunks.

```bash
./asbmutil blueprints link BLUEPRINT_ID orgDevices --file serials.csv
```

```bash
./asbmutil blueprints unlink BLUEPRINT_ID users USER_ID1 USER_ID2 --yes
```

`delete` removes a blueprint permanently and needs `--yes`.

```bash
./asbmutil blueprints delete BLUEPRINT_ID --yes
```

### Configurations, apps and packages (Apple Business Manager only)

`configurations`, `apps` and `packages` read and manage what the organization has set up in Apple Business Manager. Every subcommand prints JSON on stdout, and all three refuse to run against a School Manager credential, whose API has no such endpoints.

List configurations, optionally of one type, or show one by ID.

```bash
./asbmutil configurations list --type CUSTOM_SETTING
```

```bash
./asbmutil configurations get CONFIGURATION_ID
```

Apple returns a custom setting's profile base64-encoded. `--save-profile` writes the decoded .mobileconfig to a file.

```bash
./asbmutil configurations get CONFIGURATION_ID --save-profile Settings.mobileconfig
```

Create a custom setting from a .mobileconfig or .plist. The file is uploaded base64-encoded under its own name; `--profile-filename` records a different one. `--platforms` takes `macos`, `ios`, `tvos` and `visionos`, comma-separated. `--type` defaults to `CUSTOM_SETTING`.

```bash
./asbmutil configurations create --name "Wi-Fi Studio" --profile-file Studio.mobileconfig --platforms macos,ios
```

`update` sends only what you pass: a new name, platforms, or a replacement profile.

```bash
./asbmutil configurations update CONFIGURATION_ID --profile-file Studio-v2.mobileconfig
```

`delete` removes a configuration permanently and needs `--yes`.

```bash
./asbmutil configurations delete CONFIGURATION_ID --yes
```

List the organization's apps, or only its custom (B2B) apps, and show one by ID.

```bash
./asbmutil apps list --custom-only
```

```bash
./asbmutil apps get APP_ID
```

List the organization's packages and show one by ID, with its download URL, hash and bundle IDs.

```bash
./asbmutil packages list
```

```bash
./asbmutil packages get PACKAGE_ID
```

### Users, user groups and organizational units (Apple Business Manager only)

`users`, `user-groups` and `org-units` read the people in the organization: Managed Apple Accounts with their status, job details and roles, the user groups they belong to, and the organizational units that hold them. Every subcommand prints JSON on stdout, and each list takes `--per-page` and `--total-limit`. These are Apple Business API endpoints, so the commands refuse to run against a School Manager credential. The app shows the same data in its People view.

List the organization's users, optionally only those with one status (`NEW`, `RELEASED`, `ACTIVE`, `DEACTIVATED`, `LOCKED` or `LOCKED_FOR_SHARED_IPAD`).

```bash
./asbmutil users list --status ACTIVE
```

Show one user by ID.

```bash
./asbmutil users get USER_ID
```

List user groups, or show one by ID.

```bash
./asbmutil user-groups list
```

```bash
./asbmutil user-groups get GROUP_ID
```

`members` prints the user IDs in a group. `--details` fetches each member's user record instead, one request at a time.

```bash
./asbmutil user-groups members GROUP_ID --details
```

Organizational units work the same way.

```bash
./asbmutil org-units list
```

```bash
./asbmutil org-units members OU_ID
```

### Device management services

`mdm-servers` shows and manages device management services; every subcommand prints JSON. Each one takes a server ID or the server's name. `get` works on Apple School Manager and Apple Business Manager; `create`, `update` and `delete` are Apple Business Manager only. The app's Servers view offers the same create, rename and delete.

`get` returns the full record: status, device count, the product families the server is the default for, whether it may release devices, and when and from where it last connected.

```bash
./asbmutil mdm-servers get "Production MDM"
```

`create` needs a name and the MDM server's public key certificate, as a .cer (DER) or .pem file. `--allow-disown` lets the server release devices.

```bash
./asbmutil mdm-servers create --name "Marketing MDM" --certificate marketing-mdm.cer
```

`update` sends only what you pass: `--name`, a replacement `--certificate`, `--allow-disown` or `--no-allow-disown`, and `--default-for`, a comma-separated list of product families (`APPLE_TV`, `IPAD`, `IPHONE`, `IPOD`, `MAC`, `VISION`, `WATCH`).

```bash
./asbmutil mdm-servers update "Marketing MDM" --default-for IPAD,IPHONE
```

`delete` removes a server permanently and needs `--yes`. Apple refuses while devices are still assigned to it, so unassign them first.

```bash
./asbmutil mdm-servers delete "Marketing MDM" --yes
```

### Devices enrolled in Apple Device Management (Apple Business Manager only)

`mdm-devices` reads the devices enrolled in Apple's own device management service. `list` returns each device's ID, name, serial number, product family and enrolled user. The app's Enrolled Devices view shows the same list, with each device's management details in the inspector.

```bash
./asbmutil mdm-devices list
```

`details` takes an ID from `list` and returns the device's model, platform, OS version, last check-in, FileVault and firewall state, lock, erase and Lost Mode status, storage and network addresses.

```bash
./asbmutil mdm-devices details ENROLLED_DEVICE_ID
```

## Profile System

The profile system allows you to manage credentials for multiple ABM instances:

* **Default Profile**: If no profile is specified, uses the "default" profile
* **Named Profiles**: Create profiles with descriptive names like "school-east", "business-unit-3", etc.
* **Current Profile**: One profile is always "current" and used by default
* **Per-Command Override**: Use `--profile` on any command to override the current profile

### Profile Commands

```bash
# Create/update a profile
./asbmutil config set --profile "my-school" --client-id ... --key-id ... --pem-path ...

# List all profiles
./asbmutil config list-profiles

# Set current active profile  
./asbmutil config set-profile "my-school"

# Show current profile info
./asbmutil config show-profile

# Show specific profile credentials
./asbmutil config show --profile "my-school"

# Clear specific profile
./asbmutil config clear --profile "my-school"

# Clear all profiles
./asbmutil config clear
```

### Sample Profile Output

```bash
./asbmutil config list-profiles

Available profiles:
  business-unit-2 - business.api - created Dec 15, 2024 at 2:30 PM
  default - school.api - created Dec 10, 2024 at 10:15 AM
  school-district-2 (current) - school.api - created Dec 12, 2024 at 9:45 AM
```

### Scripting with Multiple Profiles

For automation and scripts, you can use the `--profile` option to work with multiple ABM instances without switching the current profile:

```bash
#!/bin/bash

# Script to manage multiple ABM instances
SCHOOL_PROFILE="school-district-2"
BUSINESS_PROFILE="business-unit-3"

# List devices from school instance
echo "School devices:"
asbmutil list-devices --profile "$SCHOOL_PROFILE"

# List devices from business instance  
echo "Business devices:"
asbmutil list-devices --profile "$BUSINESS_PROFILE"

# Assign devices to different MDM servers per instance
asbmutil assign --serials ABC123,DEF456 --mdm "School MDM" --profile "$SCHOOL_PROFILE"
asbmutil assign --serials GHI789,JKL012 --mdm "Business MDM" --profile "$BUSINESS_PROFILE"

# Check status on both instances
asbmutil batch-status "$ACTIVITY_ID_1" --profile "$SCHOOL_PROFILE"
asbmutil batch-status "$ACTIVITY_ID_2" --profile "$BUSINESS_PROFILE"
```

This approach is particularly useful for:

* **CI/CD pipelines** managing multiple organizations
* **Scheduled scripts** that need to operate across different ABM instances
* **Administrative tools** that aggregate data from multiple sources
* **Testing environments** where you need to validate against different ABM setups

## Export reports

Use the share sheet export button to export selection or filtered results to many formats
![ASBMUtil export](https://github.com/rodchristiansen/asbmutil/raw/main/resources/export.png?raw=true)

## CSV File Format

For bulk operations, you can use a CSV file where the first column contains device serial numbers:

```csv
P8R2K47NF5X9,MacBook Air,2023
Q7M5V83WH4L2,MacBook Pro,2022
T3N6Y94KM8P1,iMac,2024
Z9B4C72HXFW5,Mac Studio,2023
```

The tool will read only the first column (serial numbers) and ignore any additional columns.

## Sample Output

### Config Show

```bash
./asbmutil config show

SBM_CLIENT_ID=SCHOOLAPI.27f3a3b2-801f-4e0b-a23e-e526faaee089
SBM_KEY_ID=c12e9107-5d5e-421c-969c-7196b59bde98
PRIVATE_KEY=[-----BEGIN PRIVATE KEY-----…]
```

### Config Clear

```bash
./asbmutil config clear

credentials cleared
```

### List Devices

```bash
./asbmutil list-devices | jq

Page 1: found 100 devices (devices per page: 100), total so far: 100
Page 2: found 100 devices (devices per page: 100), total so far: 200
Page 3: found 100 devices (devices per page: 100), total so far: 300
Page 4: found 100 devices (devices per page: 100), total so far: 400
Page 5: found 100 devices (devices per page: 100), total so far: 500
Page 6: found 100 devices (devices per page: 100), total so far: 600
Page 7: found 100 devices (devices per page: 100), total so far: 700
Page 8: found 100 devices (devices per page: 100), total so far: 800
Page 9: found 68 devices (devices per page: 100), total so far: 868
Pagination complete: 868 total devices across 9 pages
[
  {
    "serialNumber": "P8R2K47NF5X9",
    "partNumber": "Z0RT"
  },
  {
    "serialNumber": "Q7M5V83WH4L2",
    "partNumber": "MD455C/A"
  },
  {
    "serialNumber": "T3N6Y94KM8P1",
    "partNumber": "MC834C/A"
  },
  {
    "serialNumber": "Z9B4C72HXFW5",
    "partNumber": "Z0QX"
  },
  {
    "serialNumber": "M4L8D63JKV7Q",
    "partNumber": "MQ2K2C/A"
  }
]
```

### List Devices with Total Limit

```bash
./asbmutil list-devices --total-limit 10 --show-pagination

Starting device listing with pagination details...
Total device limit: 10
Page 1: retrieved 10/100 devices (devices per page: 100), total so far: 10 [limit: 10]
  No more pages available
Reached total limit of 10 devices
Pagination complete: 10 total devices across 1 pages (limited to 10)
```

### List Devices with AppleCare Coverage

Apple's API has no bulk AppleCare endpoint (`/v1/orgDevices/{serial}/appleCareCoverage`
is one serial per call), so `--include-applecare` lists devices as usual and then fans
out per-device coverage lookups in two passes:

1. **Parallel pass** (default 4 concurrent) — fast, but Apple's HTTP/2 endpoint drops
   streams under higher concurrency, so ~10-15% of requests typically exhaust retries.
   Empirically, raising concurrency past ~4 makes failure rates much worse, not better.
2. **Sequential pass** (concurrency 1) — retries only the failed serials one at a time;
   recovers the vast majority because single in-flight requests don't trigger HTTP/2
   stream resets. Skip with `--no-applecare-retry`.

Devices without coverage omit the `appleCareCoverage` field; the built-in 429 backoff
still applies; and a stderr summary at the end distinguishes "no coverage" from
"lookup failed (retries exhausted after both passes)" so the two aren't conflated.

All progress, pass summaries, and failure lines are written to stderr — the JSON
array on stdout stays clean for `jq` or any other consumer:

```bash
./asbmutil list-devices --include-applecare | jq

# --- stderr ---
Page 1: found 100 devices ...
Pagination complete: 817 total devices across 9 pages
Fetching AppleCare coverage for 817 devices (concurrency: 4)...
  AppleCare: 25/817
  AppleCare: 50/817
  ...
AppleCare pass 1: 573 with coverage, 138 without, 106 errored
AppleCare pass 2: retrying 106 failed serials sequentially...
AppleCare pass 2: recovered 97, 9 still errored
AppleCare final: 670 with coverage, 138 without, 9 errored (retries exhausted)
Failed serials: ABC123,DEF456,...
Rerun with: asbmutil get-devices-info --serials ABC123,DEF456,...

# --- stdout (piped to jq) ---
[
  {
    "serialNumber": "P8R2K47NF5X9",
    "partNumber": "Z0RT",
    "appleCareCoverage": [
      {
        "agreementNumber": "0000000001",
        "description": "AppleCare+",
        "status": "ACTIVE",
        "startDateTime": "2025-04-17T00:00:00Z",
        "endDateTime": "2026-04-17T00:00:00Z",
        "isRenewable": true,
        "isCanceled": false
      }
    ]
  },
  {
    "serialNumber": "Q7M5V83WH4L2",
    "partNumber": "MD455C/A"
  }
]
```

`--applecare-concurrency` accepts 1-32 and defaults to 4. Lower it (e.g. 2) on
flakier networks or if you're seeing many pass-1 failures. Raising it is usually
counterproductive for this API: Apple's HTTP/2 endpoint multiplexes over one TCP
connection per host and drops streams aggressively under concurrent load, so more
parallelism means more pass-1 failures (which pass 2 then has to re-serialize
anyway). The 429/backoff retry path still applies on top of the two-pass model.

### List MDM Servers

```bash
./asbmutil list-mdm-servers | jq

[
  {
    "serverName": "Devices Added by Apple Configurator 2",
    "serverType": "APPLE_CONFIGURATOR",
    "id": "A47B2E83F92D4C1AB5E638F7C294D8E9",
    "updatedDateTime": "2023-08-15T09:22:31.045Z",
    "createdDateTime": "2023-08-15T09:22:31.042Z"
  },
  {
    "serverName": "Intune",
    "serverType": "MDM",
    "id": "B92F7A64E81C4D3F9067C2B5E8F43A71",
    "updatedDateTime": "2024-11-22T14:45:17.893Z",
    "createdDateTime": "2022-09-08T16:28:42.156Z"
  },
  {
    "serverName": "MicroMDM",
    "serverType": "MDM",
    "id": "C5E8B39F4A7D4E2C8931F6D4A2B8E5F7",
    "updatedDateTime": "2024-12-03T18:17:55.674Z",
    "createdDateTime": "2020-05-14T11:45:28.923Z"
  },
  {
    "serverName": "SimpleMDM",
    "serverType": "MDM",
    "id": "D74A1C96B8E54F3D7429E8C6F1A4B7D9",
    "updatedDateTime": "2024-11-22T14:45:17.889Z",
    "createdDateTime": "2019-03-27T13:52:18.761Z"
  }
]
```

![ASBMUtil servers list](https://github.com/rodchristiansen/asbmutil/raw/main/resources/servers.png?raw=true)

### Get Assigned MDM

> **Note:** `get-assigned-mdm` is now a hidden alias. Assigned MDM info is included in `get-devices-info` output.

```bash
./asbmutil get-assigned-mdm P8R2K47NF5X9 | jq

{
  "data": {
    "serverType": "MDM",
    "type": "mdmServers",
    "id": "C5E8B39F4A7D4E2C8931F6D4A2B8E5F7",
    "serverName": "MicroMDM"
  },
  "links": {
    "related": "https://api-school.apple.com/v1/orgDevices/P8R2K47NF5X9/assignedServer",
    "self": "https://api-school.apple.com/v1/orgDevices/P8R2K47NF5X9/relationships/assignedServer"
  }
}
```

### Get Devices Info (device attributes + AppleCare + assigned MDM)

```bash
./asbmutil get-devices-info --serials P8R2K47NF5X9 | jq

{
  "serialNumber": "P8R2K47NF5X9",
  "partNumber": "Z0RT",
  "assetTag": "ASSET-001",
  "os": "macOS",
  "deviceFamily": "Mac",
  "status": "ASSIGNED",
  "color": "SPACE_GRAY",
  "wifiMacAddress": "AA:BB:CC:DD:EE:FF",
  "bluetoothMacAddress": "FF:EE:DD:CC:BB:AA",
  "ethernetMacAddress": "11:22:33:44:55:66",
  "appleCareCoverage": [
    {
      "agreementNumber": "AC123456789",
      "description": "AppleCare+ for Mac",
      "startDateTime": "2024-01-15T00:00:00Z",
      "endDateTime": "2027-01-15T00:00:00Z",
      "status": "ACTIVE",
      "paymentType": "PAID",
      "isRenewable": true,
      "isCanceled": false
    }
  ],
  "assignedMdm": {
    "id": "C5E8B39F4A7D4E2C8931F6D4A2B8E5F7",
    "serverName": "MicroMDM",
    "serverType": "MDM"
  }
}
```

Use `--mdm` to output only assigned MDM info:

```bash
./asbmutil get-devices-info --mdm --serials P8R2K47NF5X9 | jq

{
  "id": "C5E8B39F4A7D4E2C8931F6D4A2B8E5F7",
  "serverName": "MicroMDM",
  "serverType": "MDM"
}
```

### List Devices Servers

Query device-to-server assignments in two directions:

**Which devices are on a server?** Use `--mdm`, `--server-id`, or `--all`:

```bash
./asbmutil list-devices-servers --mdm "MicroMDM" | jq

[
  {
    "serverId": "C5E8B39F4A7D4E2C8931F6D4A2B8E5F7",
    "serverName": "MicroMDM",
    "serverType": "MDM",
    "deviceCount": 727,
    "devices": [
      "P8R2K47NF5X9",
      "Z9B4C72HXFW5",
      "M4L8D63JKV7Q"
    ]
  }
]
```

**Which server is each device on?** Use `--serials` or `--csv-file`:

```bash
./asbmutil list-devices-servers --serials P8R2K47NF5X9,Q7M5V83WH4L2,NOTREAL123 | jq

Fetched 4 MDM servers
  Devices Added by Apple Configurator 2: 1 devices
  Intune: 62 devices
  MicroMDM: 727 devices
  SimpleMDM: 10 devices
[
  {
    "serialNumber": "P8R2K47NF5X9",
    "assignedMdm": {
      "id": "C5E8B39F4A7D4E2C8931F6D4A2B8E5F7",
      "serverName": "MicroMDM",
      "serverType": "MDM"
    }
  },
  {
    "serialNumber": "Q7M5V83WH4L2",
    "assignedMdm": {
      "id": "B92F7A64E81C4D3F9067C2B5E8F43A71",
      "serverName": "Intune",
      "serverType": "MDM"
    }
  },
  {
    "serialNumber": "NOTREAL123",
    "assignedMdm": null
  }
]
Done: 2/3 devices have MDM assignments
```

Both modes use efficient server-side device listing (4-5 API calls regardless of device count).

### Assign Devices

```bash
./asbmutil assign --serials P8R2K47NF5X9 --mdm Intune | jq

{
  "id": "f8a29c74-3b7e-4d2a-9c8f-1e5d4a7b2c9e",
  "createdDateTime": "2025-01-15T14:32:18.45Z",
  "mdmServerId": "B92F7A64E81C4D3F9067C2B5E8F43A71",
  "activityType": "ASSIGN_DEVICES",
  "status": "IN_PROGRESS",
  "mdmServerName": "Intune",
  "deviceCount": 1,
  "mdmServerType": "MDM",
  "updatedDateTime": "",
  "deviceSerials": [
    "P8R2K47NF5X9"
  ]
}
```

### Pre-flight serial verification

Apple's `orgDeviceActivities` endpoint accepts any serial you send it — including serials that aren't in your School/Business Manager account yet (e.g. a reseller issued a shipment notice but hasn't registered the device) or that are simply mistyped. The activity comes back `IN_PROGRESS` and `batch-status` later reports `COMPLETED`, even though nothing was assigned because the device never existed.

To catch this, `assign` and `unassign` verify every serial against `GET /v1/orgDevices/{id}` before submitting. Serials that return HTTP 404 are reported on stderr and excluded; only confirmed devices are sent on for the activity. If none of the serials are valid, the command aborts without creating an activity.

The verification adds one lightweight API call per serial (fanned out with bounded concurrency). To skip it and submit serials as-is — restoring the old behavior — pass `--skip-verify`:

```bash
./asbmutil assign --csv-file devices.csv --mdm "Intune" --skip-verify
```

The JSON activity result is still printed to stdout; verification diagnostics go to stderr, so piping to `jq` is unaffected.

### Post-assignment confirmation

Pre-flight verification catches serials that don't exist before you submit, but the activity itself is still fire-and-forget — `IN_PROGRESS` followed by a `COMPLETED` batch status doesn't by itself prove each device landed on the intended MDM. Pass `--confirm` to close that loop:

```bash
./asbmutil assign --serials P8R2K47NF5X9 --mdm "Intune" --confirm
```

With `--confirm`, after submitting, `asbmutil` polls the activity until it reaches a terminal state, then re-queries each device's assigned server and reconciles it against the intended end state (on the target MDM for `assign`, off it for `unassign`). It reports how many devices reached the expected state and lists any that didn't, then exits non-zero if any device is unaccounted for — so a script can treat a partial assignment as a failure.

Tune the polling with `--confirm-interval` (seconds between polls, default 10) and `--confirm-timeout` (max seconds to wait, default 240). As with verification, the activity JSON goes to stdout and all confirmation output goes to stderr.

## Network proxy

`asbmutil` honors the macOS system proxy / PAC by default — no configuration needed in most managed environments.

For headless or container use you can also set the standard env vars:

```bash
export HTTPS_PROXY=http://proxy.corp.example:8080
export NO_PROXY=*.internal.example,localhost
```

`HTTPS_PROXY` is preferred (all API traffic is HTTPS); `HTTP_PROXY` is honored as a fallback. `NO_PROXY` is matched against the auth host (`account.apple.com`) and the scope-specific API host (`api-business.apple.com` or `api-school.apple.com`); if every host is bypassed, the env-var proxy is skipped and the system proxy applies. Lowercase variants (`https_proxy`, etc.) work too.

Proxies that require authentication should rely on system credentials (Negotiate/Kerberos via macOS); embedded `user:pass@` in the proxy URL is not currently extracted.

## Resuming large device pulls

For organizations with tens of thousands of devices in ABM/ASM, a full `list-devices` pull can run long enough to hit a transient timeout or network blip. Pass `--resume` to make the pull restartable:

```bash
asbmutil list-devices --resume --devices-per-page 500 > devices.json
```

With `--resume`:

* After each successful page, a small checkpoint (cursor + counts) is written to `~/.config/asbmutil/state/<profile>-list-devices.json` and that page's devices are appended to a sibling `<profile>-list-devices.jsonl` spool. Both files are mode `0600` under a `0700` directory.
* If the run fails partway, simply re-run the same command. The next invocation reads the checkpoint, replays devices from the spool, starts from the saved cursor, and continues until the pull completes.
* On successful completion of the whole command — including any post-listing steps like AppleCare enrichment — both files are removed so the next fresh `--resume` run starts clean.

Tips for very large fleets:

* Reduce `--devices-per-page` (try `500` or `250`) — smaller pages return faster and are less likely to hit the per-request timeout.
* Combine with `--show-pagination` to see live progress on stderr.
* `--include-applecare` can be combined with `--resume`: resume covers the device-listing stage, AppleCare enrichment then runs on the completed list, and the state files are only cleared once enrichment and output finish successfully.

## Apple API coverage

[`docs/apple-api/COVERAGE.md`](docs/apple-api/COVERAGE.md) lists every endpoint Apple documents for the School Manager and Business APIs and whether asbmutil implements it. A weekly workflow compares Apple's published docs against that record and opens an `apple-api` issue when a new release lands. To run the same check locally:

```bash
scripts/apple-api-watch.py check
```

## Requirements

* macOS 27 or newer  
* Xcode 16 or newer (Swift 6 toolchain)  
* AxM API Account

## Code Signing & Notarization

### Using Makefile (Recommended)

The easiest way to build a signed and notarized binary:

```bash
# One command to build, sign, notarize, and install
make release

# Or step by step
make build      # Build release binary
make sign       # Sign with Developer ID
make notarize   # Submit for notarization
make install    # Install to /usr/local/bin
```

See the [Quick setup](#quick-setup) section for notarization credential setup.

### Manual Process

For distribution, sign and notarize the binary manually:

```bash
# Sign the binary
codesign --force --sign "Developer ID Application: Your Name (TEAM_ID)" .build/release/asbmutil

# Verify signing
codesign --verify --verbose .build/release/asbmutil

# Create a zip for notarization
zip asbmutil.zip .build/release/asbmutil

# Submit for notarization using API key
xcrun notarytool submit asbmutil.zip \
  --key AuthKey_KEY_ID.p8 \
  --key-id KEY_ID \
  --issuer ISSUER_ID \
  --wait

# OR submit for notarization using keychain profile
xcrun notarytool submit asbmutil.zip \
  --keychain-profile "notarytool-profile" \
  --wait

# Staple the notarization ticket
xcrun stapler staple .build/release/asbmutil
```

To set up a keychain profile for notarization:

```bash
xcrun notarytool store-credentials "notarytool-profile" \
  --apple-id "your-apple-id@example.com" \
  --team-id "TEAM_ID" \
  --password "app-specific-password"
```

## Contributing

PRs welcomed!

## License

MIT
