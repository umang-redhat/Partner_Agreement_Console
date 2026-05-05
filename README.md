# Partner Agreement Console

A Salesforce Lightning application for viewing and managing partner agreement acceptance across your partner ecosystem.

## Overview

The Partner Agreement Console provides a centralised interface with three functional views:

- **Catalog** — Lists all agreement types defined in Custom Metadata. Displays live acceptance counts per type.
- **Coverage** — Drills into a single agreement type with acceptance metrics (Accepted, Needs Acceptance, Pending, Failed) and a paginated list of partner accounts and their status.
- **Search** — Full-featured search across all partner agreement records with filters for account, MDM ID, agreement type, status, and date range. Supports bulk ID export and re-acceptance workflows.

## Project Structure

```
force-app/main/default/
├── applications/           Lightning app definition
├── classes/                Apex — controller, selector, constants, tests
├── customMetadata/         Seeded Partner Agreement Type records
├── lwc/
│   ├── partnerAgreementConsole/    Parent router component (tab page)
│   └── partnerAgreementSearch/     Search component (standalone + embedded)
├── objects/
│   ├── Partner_Agreement__c/       Custom object — agreement records
│   └── Partner_Agreement_Type__mdt/ Custom Metadata — agreement type catalogue
├── permissionsets/         Partner_Agreement_Admin permission set
└── tabs/                   Lightning tab definition
```

## Prerequisites

- [Salesforce CLI](https://developer.salesforce.com/tools/salesforcecli) (`sf`) installed
- Access to a Salesforce org (sandbox, scratch org, or production)

## Quick Start

### Deploy to a scratch org

```bash
# Authenticate
sf org login web --alias my-org

# Create a scratch org
sf org create scratch \
  --definition-file config/project-scratch-def.json \
  --alias pac-scratch \
  --duration-days 30

# Push source
sf project deploy start --target-org pac-scratch

# Assign the permission set
sf org assign permset \
  --name Partner_Agreement_Admin \
  --target-org pac-scratch

# Open the org
sf org open --target-org pac-scratch
```

### Deploy to an existing org

```bash
sf project deploy start \
  --source-dir force-app \
  --target-org <alias> \
  --test-level RunLocalTests
```

## Running Tests

```bash
sf apex run test \
  --class-names PartnerAgreementControllerTest \
  --target-org <alias> \
  --result-format human \
  --code-coverage
```

## Adding a New Agreement Type

No code or deployment required. In **Setup → Custom Metadata Types → Partner Agreement Type → Manage Records → New**:

1. Set **Label** (display name shown in the catalog)
2. Set **PDF / Tenant ID** (`Pdf_Id__c`) — must match `Agreement_Type_Id__c` on associated agreement records
3. Set **Version**, **Description**, **Status** (`Active`), and **Effective Date**
4. Save — the new type appears in the catalog on next page load

## Key Design Decisions

| Decision | Rationale |
|----------|-----------|
| Custom Metadata for agreement types | Admins can add, remove, or update agreement types without any code changes or redeployment |
| Single Apex controller (`PartnerAgreementController`) | One facade with inner DTOs keeps the API surface minimal and testable |
| JSON string for search/bulk calls | Avoids Apex inner-class deserialisation issues when complex objects are passed from LWC |
| `USER_MODE` on dynamic SOQL | Enforces field-level security automatically without manual FLS checks |
| `with sharing` on all Apex | Respects org sharing rules throughout |

## Documentation

See [TECHNICAL.md](./TECHNICAL.md) for full technical documentation including:

- Architecture diagram and data flow
- Complete data model (CMT + custom object fields)
- Apex class reference (all methods, DTOs, test cases)
- LWC component reference (API, wires, state, methods)
- Navigation and URL state parameters
- Security model
- Known limitations
- Step-by-step extension guides
- Full deployment checklist

## Salesforce API Version

`65.0`
