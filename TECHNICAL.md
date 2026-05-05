# Partner Agreement Console — Technical Documentation

## Table of Contents

1. [Project Overview](#1-project-overview)
2. [Architecture](#2-architecture)
3. [Data Model](#3-data-model)
4. [Apex Layer](#4-apex-layer)
5. [Lightning Web Components](#5-lightning-web-components)
6. [Seeded Metadata Records](#6-seeded-metadata-records)
7. [Permission Set](#7-permission-set)
8. [Navigation & URL State](#8-navigation--url-state)
9. [Security Model](#9-security-model)
10. [Known Limitations & Technical Debt](#10-known-limitations--technical-debt)
11. [Extending the Application](#11-extending-the-application)
12. [Deployment Guide](#12-deployment-guide)

---

## 1. Project Overview

The **Partner Agreement Console** is a Salesforce Lightning application that provides a centralised interface for viewing and managing partner agreements. It consists of three functional areas:

| View | Purpose |
|------|---------|
| **Catalog** | Displays all agreement types defined in Custom Metadata. Shows live acceptance counts per type. |
| **Coverage** | Deep-dives into a single agreement type — metrics tiles (Accepted, Needs Acceptance, Pending, Failed) plus a paginated list of partner accounts and their acceptance status. |
| **Search** | Full-featured search across all `Partner_Agreement__c` records with filters for account, MDM ID, type, status, and activation date range. Supports bulk ID export and re-acceptance workflows. |

**Salesforce API version:** 65.0  
**Development model:** Salesforce DX (source-tracked)  
**Package path:** `force-app/main/default`

---

## 2. Architecture

### Component diagram

```
┌──────────────────────────────────────────────────────────────────┐
│  Lightning App: Partner Agreement Console                        │
│                                                                  │
│  ┌────────────────────────────────────────────────────────────┐  │
│  │  partnerAgreementConsole  (parent / router LWC)            │  │
│  │                                                            │  │
│  │  View = 'catalog'   ──── catalog datatable                 │  │
│  │  View = 'coverage'  ──── coverage metrics + datatable      │  │
│  │  View = 'search'    ──┬─ c-partner-agreement-search        │  │
│  │                       │    (embedded=true,                 │  │
│  │                       │     agreement-type-filter=...)     │  │
│  └───────────────────────┼────────────────────────────────────┘  │
│                          │                                        │
│  ┌───────────────────────┘                                        │
│  │  partnerAgreementSearch  (also standalone tab)                 │
│  └────────────────────────────────────────────────────────────┘  │
└──────────────────────────────────────────────────────────────────┘

         ↕ @wire / imperative AuraEnabled calls

┌──────────────────────────────────────────────────────────────────┐
│  PartnerAgreementController   (with sharing, Apex façade)        │
│   ├── getCatalogFromMetadata()   ─── Partner_Agreement_Type__mdt │
│   ├── getCoverageMetrics()       ─┐                              │
│   ├── getCoverageAccounts()      ─┤                              │
│   ├── searchAgreements()         ─┼── PartnerAgreementSelector   │
│   ├── getAllAgreementIds()        ─┤      └─ Partner_Agreement__c │
│   └── getAgreementTypeOptions()  ─┘                              │
└──────────────────────────────────────────────────────────────────┘
```

### Data flow

1. **Catalog load:** `partnerAgreementConsole` wires `getCatalogFromMetadata` with fixed params (`searchText=''`, `statusFilter='ALL'`). Apex queries all CMT records and merges live agreement counts from a `GROUP BY Agreement_Type_Id__c` aggregate on `Partner_Agreement__c`. Catalog sorting and text filtering happen **client-side** on the returned array.

2. **Coverage load:** Triggered only when the component deep-links in via URL state (`c__view=coverage`, `c__ckey=<catalogKey>`). `getCoverageMetrics` is called first, then `getCoverageAccounts` for the paginated account list.

3. **Search:** The parent component switches to `view='search'` and passes an `agreementTypeFilter` into the child `partnerAgreementSearch` as a public `@api` property. The child serialises all filters into a JSON string and calls `searchAgreements`. A separate `getAllAgreementIds` call supports bulk selection workflows.

---

## 3. Data Model

### 3.1 Custom Metadata Type — `Partner_Agreement_Type__mdt`

Defines the **catalogue of agreement types**. Records are managed in **Setup → Custom Metadata Types** — no code deployment is required to add, update, or deactivate an agreement type.

| Field | API Name | Type | Purpose |
|-------|----------|------|---------|
| Label | *(standard)* | Text | Display name of the agreement type (e.g. "Code of Conduct") |
| PDF / Tenant ID | `Pdf_Id__c` | Text(255) | Primary link key. Matches `Agreement_Type_Id__c` on agreement records. If blank, a legacy key (`Label + TAB + Version`) is used. |
| Version | `Version__c` | Text(50) | Agreement version string (e.g. "1.0", "3.1") |
| Description | `Description__c` | Long Text | Human-readable description shown in the catalog table |
| Status | `Status__c` | Text(20) | Lifecycle status. Values: `Active`, `Deprecated`. Used to filter type options in Search. |
| Effective Date | `Effective_Date__c` | Date | Date the agreement type became effective |
| Deprecation Date | `Deprecation_Date__c` | Date | Date the agreement type was or will be deprecated |

**Catalog key logic (in `PartnerAgreementController`):**

```
if (Pdf_Id__c is not blank) → catalogKey = Pdf_Id__c
else                        → catalogKey = Label + '\t' + Version   (legacy)
```

The `FilterBuilder.withCatalogKey` method handles both formats when querying `Partner_Agreement__c`.

---

### 3.2 Custom Object — `Partner_Agreement__c`

Stores the actual agreement acceptance records — one record per partner account per agreement type.

**Auto-number:** `A-{0000}`  
**Sharing model:** Read/Write (OWD: Private for external)

#### Relationships

| Field | API Name | Type | Related Object | Relationship Name |
|-------|----------|------|----------------|-------------------|
| Account | `Account__c` | Lookup | Account | Partner_Agreements |
| Signed By | `Contact__c` | Lookup | Contact | Partner_Agreements |
| Partner Type | `Partner_Type__c` | Lookup | ChannelProgram | Partner_Agreements |

#### Key Fields

| Field | API Name | Type | Notes |
|-------|----------|------|-------|
| Agreement Name | `Agreement_Name__c` | Text(255) | Legacy type identifier; matches CMT Label on pre-`Pdf_Id__c` records |
| Agreement Type ID | `Agreement_Type_Id__c` | Text(255) | Primary type identifier; matches `Pdf_Id__c` on the CMT record |
| External Agreement ID | `Agreement_ID__c` | Text(255) | External/display identifier; used in search filters |
| Version | `Version__c` | Text(255) | Version of the agreement signed |
| Agreement Link | `Agreement_Link__c` | URL | Link to the agreement document |
| MDM ID | `MDM_ID__c` | Text(255) | Master Data Management identifier for the account |
| Acceptance Date | `Activation_Date__c` | Date | Date the agreement was accepted (UI label differs from API name) |
| Expiration Date | `Expiration_Date__c` | Date | — |
| Status | `Activation_Status__c` | Picklist (restricted) | `Needs Acceptance`, `Accepted`, `Pending`, `Failed`, `Archived` |
| Source | `Source__c` | Text(255) | Origin system |
| TNC Event Code | `TNC_Event_Code__c` | Text(255) | Terms & Conditions event code |
| TNC Site Code | `TNC_Site_Code__c` | Text(255) | Terms & Conditions site code |
| Partner Type Name | `Partner_Type_Name__c` | Formula (Text) | `Partner_Type__r.Name` — read-only convenience formula |

---

## 4. Apex Layer

### 4.1 `PartnerAgreementConstants`

Shared constant pool consumed by both `PartnerAgreementSelector` and `PartnerAgreementController`. Contains no instance methods.

| Constant | Value | Purpose |
|----------|-------|---------|
| `STATUS_ACCEPTED` | `'Accepted'` | — |
| `STATUS_NEEDS_ACCEPTANCE` | `'Needs Acceptance'` | — |
| `STATUS_PENDING` | `'Pending'` | — |
| `STATUS_FAILED` | `'Failed'` | — |
| `STATUS_ARCHIVED` | `'Archived'` | — |
| `VALID_STATUSES` | `Set<String>` of all five | Input validation |
| `TAB_TO_STATUS` | `Map<String,String>` | Translates UI tab keys (`'ACCEPTED'`, `'NEEDS_ACCEPTANCE'`, `'PENDING'`, `'FAILED'`) to DB picklist values |
| `DEFAULT_PAGE_SIZE` | `10` | — |
| `MAX_PAGE_SIZE` | `100` | Server-side page size cap |
| `MAX_OFFSET` | `2000` | Mirrors Salesforce SOQL `OFFSET` platform limit |
| `MAX_BULK_IDS` | `50000` | Cap for bulk ID retrieval in `getAllAgreementIds` |

---

### 4.2 `PartnerAgreementSelector`

**Access modifier:** `with sharing`  
**Purpose:** All SOQL against `Partner_Agreement__c`. Dynamic queries use `Database.queryWithBinds` / `Database.countQueryWithBinds` with `AccessLevel.USER_MODE` to enforce field-level security automatically.

#### Field sets

| Set | Fields |
|-----|--------|
| `SEARCH_FIELDS` | Id, Name, Agreement_Name__c, Account__r.Name, MDM_ID__c, Activation_Status__c, Activation_Date__c, Expiration_Date__c, Agreement_Link__c |
| `COVERAGE_FIELDS` | Id, Account__c, Account__r.Name, MDM_ID__c, Contact__c, Contact__r.Name, Agreement_ID__c, Version__c, Activation_Date__c, Activation_Status__c, Partner_Type__r.Name |

#### `FilterBuilder` (inner class)

Composable WHERE clause builder. Each `with*` method appends to an internal `List<String>` conditions and a `Map<String,Object>` binds map. All methods return `this` for chaining.

| Method | Parameter | Behaviour |
|--------|-----------|-----------|
| `withAccountName` | `String value` | LIKE `%value%` on `Account__r.Name` |
| `withMdmId` | `String value` | LIKE `%value%` on `MDM_ID__c` |
| `withAgreementType` | `String value` | Exact match on `Agreement_Name__c` unless value is blank or `'ALL'` |
| `withStatus` | `String value` | Exact match on `Activation_Status__c`; only applied when value is in `VALID_STATUSES` |
| `withActivationFrom` | `Date value` | `Activation_Date__c >= value` |
| `withActivationTo` | `Date value` | `Activation_Date__c <= value` |
| `withCatalogKey` | `String catalogKey` | If no `\t`: `Agreement_Type_Id__c = catalogKey`. If `\t` present: legacy split on name/version → `Agreement_Name__c` + optional `Version__c` condition |
| `withAcceptanceTab` | `String tab` | Maps tab key via `TAB_TO_STATUS` → `Activation_Status__c` filter |
| `withSearchText` | `String value` | OR across Account name LIKE, MDM ID LIKE, Contact name LIKE, Agreement_ID__c LIKE |
| `toWhereClause()` | — | Returns `' WHERE cond1 AND cond2 ...'` or `''` |
| `getBinds()` | — | Returns a clone of the binds map |

#### Static query methods

| Method | Returns | Notes |
|--------|---------|-------|
| `isAccessible()` | `Boolean` | Schema describe check on `Partner_Agreement__c` |
| `countByFilter(whereClause, binds)` | `Integer` | `SELECT COUNT()` with binds, `USER_MODE` |
| `searchPage(whereClause, binds, orderBy, pageSize, offset)` | `List<SObject>` | `SEARCH_FIELDS`; ORDER BY is caller-supplied (sanitised by controller) |
| `selectIdsAndAccounts(whereClause, binds, fetchLimit)` | `List<SObject>` | `Id, Account__c` only; used by `getAllAgreementIds` |
| `coverageMetrics(whereClause, binds)` | `List<SObject>` | Aggregate `COUNT(Id)` grouped by `Activation_Status__c` |
| `coverageAccounts(whereClause, binds, pageSize, offset)` | `List<SObject>` | `COVERAGE_FIELDS`; ORDER BY `Account__r.Name NULLS LAST` |
| `catalogCountByTypeId()` | `List<AggregateResult>` | `GROUP BY Agreement_Type_Id__c`; returns `(pdfId, cnt)` pairs |

---

### 4.3 `PartnerAgreementController`

**Access modifier:** `with sharing`  
**Purpose:** Single Apex façade for both LWC components. Owns all DTO inner classes, validation, mapping, and business logic. Delegates data access entirely to `PartnerAgreementSelector`.

#### Inner DTOs (`@AuraEnabled` fields)

| DTO | Fields |
|-----|--------|
| `CatalogRow` | `catalogKey`, `agreementName`, `version`, `description`, `displayStatus`, `statusBadgeClass`, `accountCount`, `accountsCoveredLabel`, `createdDateOnly` |
| `CoverageMetrics` | `totalAccounts`, `accepted`, `needsAcceptance`, `pending`, `failed` |
| `CoverageRequest` | `catalogKey`, `acceptanceTab`, `searchText`, `pageSize`, `pageNumber` |
| `CoverageAccountRow` | `agreementId`, `accountId`, `accountName`, `mdmId`, `contactId`, `contactName`, `externalAgreementId`, `version`, `activationDate`, `partnerTypeName`, `statusLabel`, `statusBadgeClass` |
| `CoverageResult` | `rows` (List\<CoverageAccountRow\>), `totalCount` |
| `TypeOption` | `label`, `value` |
| `SearchRequest` | `accountName`, `mdmId`, `agreementTypeName`, `activationStatus`, `activationDateFrom/To` (Date), `pageSize`, `pageNumber`, `sortField`, `sortDirection` |
| `SearchRow` | `agreementId`, `accountName`, `mdmId`, `activationStatus`, `activationDate`, `agreementLink`, `agreementName`, `activationStatusBadgeClass` |
| `SearchResult` | `rows`, `totalCount`, `isPageCapped` |
| `AllIdsResult` | `ids`, `uniqueAccountCount`, `isTruncated` |

#### `@AuraEnabled` methods

| Method | Cacheable | Parameters | Returns | Summary |
|--------|-----------|------------|---------|---------|
| `getCatalogFromMetadata` | ✅ | `String searchText`, `String statusFilter` | `List<CatalogRow>` | Queries all CMT records; merges live agreement counts; applies optional text/status filter |
| `getCoverageMetrics` | ❌ | `String catalogKey` | `CoverageMetrics` | Counts agreements by status for a given catalog key |
| `getCoverageAccounts` | ❌ | `CoverageRequest req` | `CoverageResult` | Paginated account coverage list for a catalog key; supports tab and text filters |
| `getAgreementTypeOptions` | ✅ | *(none)* | `List<TypeOption>` | Returns active CMT labels as picklist options for the Search filter |
| `searchAgreements` | ❌ | `String reqJson` | `SearchResult` | Full search with all filters, sort, and pagination; accepts JSON string to avoid Apex inner-class serialisation issues |
| `getAllAgreementIds` | ❌ | `String reqJson` | `AllIdsResult` | Returns up to 50,000 agreement IDs matching current filters; sets `isTruncated` if cap exceeded |

**Why JSON for `searchAgreements` / `getAllAgreementIds`:** Apex inner class instances passed from LWC via complex objects can deserialise as `null` in some Salesforce environments. These methods accept a raw JSON string and use `JSON.deserialize` internally, which is reliable.

**Sort injection defence (`buildOrderBy`):** A whitelist maps LWC-facing pseudo-field names to real SOQL field paths. Any unrecognised `sortField` falls back to `LastModifiedDate DESC NULLS LAST, Name`.

---

### 4.4 `PartnerAgreementControllerTest`

**Annotations:** `@IsTest`, `SeeAllData=false`

#### `@TestSetup`

Creates:
- 2 `Account` records
- 3 `Partner_Agreement__c` records:
  - `Agreement_Type_Id__c = 'COC-v1'`, status `Accepted`, Account 1
  - `Agreement_Type_Id__c = 'COC-v1'`, status `Needs Acceptance`, Account 2
  - `Agreement_Type_Id__c = 'COC-v1'`, status `Archived`, Account 1

#### Test methods

| Method | What it validates |
|--------|------------------|
| `getCatalogReturnsRows` | Catalog returns non-empty list |
| `getCatalogActiveFilter` | Active filter returns ≤ total result from ALL filter |
| `getCoverageMetricsForKnownKey` | Metrics for `COC-v1` return correct accepted/needsAcceptance/total counts |
| `getCoverageMetricsBlankKey` | Blank key returns all-zero metrics |
| `getCoverageAccountsPagination` | Page 1 returns results; page 2 stays within bounds |
| `getCoverageAccountsTabFilter` | Accepted tab returns only Accepted records |
| `getCoverageAccountsNullRequest` | Null `CoverageRequest` returns empty result gracefully |
| `getAgreementTypeOptions` | Returns at least one type option |
| `searchByAccountPagination` | Search by account name returns paginated results |
| `searchByMdmAndDateRange` | Combined MDM + date range filter returns expected rows |
| `searchEmptyFiltersReturnsAll` | Blank filter request totals all 3 test records |
| `searchInvalidJson` | Malformed JSON string throws `AuraHandledException` |
| `getAllAgreementIdsWithFilters` | Returns correct IDs for account filter |
| `getAllAgreementIdsUniqueAccounts` | `uniqueAccountCount` reflects distinct accounts |

---

## 5. Lightning Web Components

### 5.1 `partnerAgreementConsole`

**Role:** Parent router component. Manages view state (`catalog`, `coverage`, `search`) and handles all navigation via `lightning/navigation` + `CurrentPageReference`.

**Exposed as:** Lightning tab (`Partner_Agreement_Console`) and URL-addressable page.

#### Public API

This component has no `@api` properties — it is a top-level page component, not a child.

#### Key reactive state

| Property | Type | Default | Purpose |
|----------|------|---------|---------|
| `view` | `@track String` | `'catalog'` | Active view |
| `catalogRows` | `Array` | `[]` | Rows returned from `getCatalogFromMetadata` wire |
| `catalogSortField` | `@track String` | `'accountCount'` | Catalog datatable sort field |
| `catalogSortDirection` | `@track String` | `'desc'` | Catalog datatable sort direction |
| `coverageCatalogKey` | `@track String` | — | Key of the agreement type currently in coverage view |
| `coverageTab` | `@track String` | `'ALL'` | Active tab in coverage view |
| `coverageMetrics` | Object | zeros | Metrics tiles data for coverage view |
| `coverageRows` | Array | `[]` | Paginated coverage account rows |
| `coveragePageNumber` | Number | `1` | — |
| `coveragePageSize` | Number | `9` | — |
| `coverageSelectedRows` | Array | `[]` | Selected rows in coverage datatable |
| `searchAgreementTypeFilter` | `@track String` | `''` | Passed to embedded search child as `agreement-type-filter` |
| `searchEmbedded` | Boolean | `true` | Always `true`; passed to child as `embedded` |

#### Wires

| Wire | Params | Effect |
|------|--------|--------|
| `getCatalogFromMetadata` | `{ searchText: '', statusFilter: 'ALL' }` | Populates `catalogRows`. Params are fixed at design time — catalog text/status filtering is done client-side on the sorted array. |
| `CurrentPageReference` | — | Reads URL state on first load to restore view, coverage key, coverage tab, and search agreement type filter. See [Section 8](#8-navigation--url-state). |

#### Methods

| Method | Trigger | Behaviour |
|--------|---------|-----------|
| `openCoverage(row)` | Catalog row action `open_coverage` | Sets `searchAgreementTypeFilter = row.agreementName`, switches to `view = 'search'`, navigates with URL state `c__agreementType`. *(Note: despite the method name, this opens the **Search** view pre-filtered, not the Coverage view.)* |
| `openCoverageView(row)` | *(not currently wired to a row action)* | Would set coverage key and navigate to `view = 'coverage'` — available for future wiring |
| `loadCoverageData()` | URL deep-link into coverage view | Calls `getCoverageMetrics` then `loadCoverageAccounts` |
| `loadCoverageAccounts()` | Pagination / tab change in coverage | Calls `getCoverageAccounts` with current key, tab, search text, page |
| `handleCoverageSearch` | Search input change in coverage | Resets to page 1, calls `loadCoverageAccounts` |
| `handleCoverageTabChange` | Tab button click in coverage | Resets to page 1, calls `loadCoverageAccounts` |
| `handleCoverageSort` | Datatable sort in coverage | Placeholder — sorting not yet wired to Apex re-fetch |
| `handleCatalogSort` | Datatable header click in catalog | Client-side sort of `catalogRows` |
| `goBackToCatalog` | Back button in coverage/search | Resets state, navigates to `view = 'catalog'` |
| `openAdvancedSearch` | "Advanced Search" link in catalog | Clears `searchAgreementTypeFilter`, switches to `view = 'search'` |
| `navigateTabWithState(state)` | All navigation | Uses `NavigationMixin` → `standard__navItemPage` for `Partner_Agreement_Console` tab |

#### Catalog columns (hardcoded)

```javascript
CATALOG_COLUMNS = [
  { label: 'Agreement Name',   fieldName: 'agreementName',   sortable: true },
  { label: 'Version',          fieldName: 'version',         sortable: true },
  { label: 'Description',      fieldName: 'description' },
  { label: 'Status',           fieldName: 'displayStatus',   sortable: true },
  { label: 'Accounts Covered', fieldName: 'accountsCoveredLabel', sortable: true },
]
```

---

### 5.2 `partnerAgreementSearch`

**Role:** Self-contained search and bulk-management component. Functions both standalone (its own Lightning tab) and embedded inside `partnerAgreementConsole`.

**Exposed as:** Lightning tab (`partnerAgreementSearch`) and child component.

#### Public API

| Property | Type | Purpose |
|----------|------|---------|
| `embedded` | `@api Boolean` | When `true`: hides standalone title, wires to parent URL state on first load only, auto-executes search on agreement type change |
| `agreementTypeFilter` | `@api String` | Pre-selects an agreement type in the filter panel when set by the parent component |

#### Wires

| Wire | Effect |
|------|--------|
| `CurrentPageReference` | **Embedded:** On first wire call, applies `agreementTypeFilter` into filter state and calls `executeSearch`. Subsequent URL changes are ignored. **Standalone:** Reads `c__agreementType` and `c__status` from URL state, resets filters, calls `executeSearch`. |
| `getAgreementTypeOptions` | Populates `typeOptions` picklist. Called once in `connectedCallback`. |

#### Key methods

| Method | Purpose |
|--------|---------|
| `executeSearch()` | Builds full `SearchRequest` JSON, increments `requestToken` for race-guard, calls `searchAgreements`, updates rows/totals |
| `buildFilterJson()` | Serialises current filter state (without pagination/sort) for `getAllAgreementIds` |
| `readFiltersFromDom()` | Reads current filter values from DOM elements via `data-id` selectors |
| `handleSelectAllResults` | Calls `getAllAgreementIds`; merges all returned IDs into `selectedRows`; shows truncation alert if `isTruncated` |
| `handleSendForReacceptance` | Opens confirmation modal; on confirm, shows a success toast (no Apex integration in current version) |
| `handleSort` | Captures new sort field/direction; calls `executeSearch` |
| `handlePreviousPage / handleNextPage` | Adjusts `currentPage`; calls `executeSearch` |
| `handleRowSelection` | Merges page-level row selections across pages into `selectedRows` |

#### Search datatable columns (hardcoded)

```javascript
columns = [
  { label: 'Account Name',    fieldName: 'accountName',    sortable: true },
  { label: 'MDM ID',          fieldName: 'mdmId',          sortable: true },
  { label: 'Agreement Type',  fieldName: 'agreementName',  sortable: true },
  { label: 'Status',          fieldName: 'activationStatus', ... },
  { label: 'Acceptance Date', fieldName: 'activationDate', type: 'date', sortable: true },
  { label: 'Agreement Link',  fieldName: 'agreementLink',  type: 'url' },
]
```

---

## 6. Seeded Metadata Records

Four `Partner_Agreement_Type__mdt` records are included in the source and deployed with the package:

| Developer Name | Label | PDF ID (`Pdf_Id__c`) | Version | Status | Effective Date |
|----------------|-------|----------------------|---------|--------|----------------|
| `Code_of_Conduct` | Code of Conduct | `COC-v1` | 1.0 | Active | 2024-01-01 |
| `MDF_Agreement` | MDF Agreement | `MDF-v2` | 2.0 | Active | 2024-04-01 |
| `Rebate_TCs` | Rebate T&Cs | `RTC-v3.1` | 3.1 | Active | 2025-01-01 |
| `Technology_Alliance_NDA` | Technology Alliance NDA | `NDA-v1` | 1.0 | Active | 2023-07-01 |

---

## 7. Permission Set

**API name:** `Partner_Agreement_Admin`  
**Purpose:** Grants access to the application, object, and all fields for admin-level users.

| Category | Access |
|----------|--------|
| App | Partner Agreement Console (visible) |
| Tab | `Partner_Agreement_Console` (visible) |
| `Partner_Agreement__c` | Create, Read, Edit, Delete, View All, Modify All |
| `Account` | Read |
| `ChannelProgram` | Read |
| All `Partner_Agreement__c` fields | Read + Edit (except `Partner_Type_Name__c` formula: Read only) |
| Apex classes | `PartnerAgreementController` *(see note below)* |

> **Note:** The permission set XML currently references `PartnerAgreementConsoleController` and `PartnerAgreementSearchController` — class names from an earlier version. These must be updated to `PartnerAgreementController` to match the deployed class name before the permission set will work correctly.

---

## 8. Navigation & URL State

The application uses `lightning/navigation` with `standard__navItemPage` (tab-based navigation) and persists state in the URL via `CurrentPageReference.state` parameters.

| State Parameter | Key | Values / Format |
|-----------------|-----|----------------|
| View | `c__view` | `'catalog'`, `'coverage'`, `'search'` |
| Catalog key | `c__ckey` | URL-encoded `catalogKey` (e.g. `COC-v1` or `Label%09Version`) |
| Coverage title | `c__title` | Agreement type display name |
| Coverage subtitle | `c__subtitle` | Descriptive subtitle |
| Coverage tab | `c__tab` | `'ALL'`, `'ACCEPTED'`, `'NEEDS_ACCEPTANCE'`, `'PENDING'`, `'FAILED'` |
| Agreement type filter | `c__agreementType` | Agreement type label; URL-encoded |
| Status filter | `c__status` | `Activation_Status__c` value; used by standalone search |

Deep-linking to the coverage view for a specific agreement type:

```
/lightning/n/Partner_Agreement_Console?c__view=coverage&c__ckey=COC-v1&c__title=Code%20of%20Conduct&c__tab=ALL
```

---

## 9. Security Model

| Layer | Enforcement |
|-------|-------------|
| Sharing rules | Both `PartnerAgreementController` and `PartnerAgreementSelector` are declared `with sharing` |
| Field-level security | Dynamic SOQL uses `Database.queryWithBinds` / `Database.countQueryWithBinds` with `AccessLevel.USER_MODE`, which enforces FLS automatically |
| SOQL injection | All dynamic filters use named bind variables via `getBinds()` map — no string concatenation of user input into query predicates |
| ORDER BY injection | `buildOrderBy` in the controller uses a strict whitelist; any unrecognised field falls back to a safe default |
| Object accessibility | `PartnerAgreementSelector.isAccessible()` is checked before any query in coverage and search paths; inaccessible → empty result, not an error |
| Apex access | Controlled via Permission Set (see Section 7) |

> **Deviation:** `PartnerAgreementSelector.catalogCountByTypeId()` uses standard inline SOQL (not `queryWithBinds` with `USER_MODE`). This is read-only and has no user input, but it does not enforce FLS via the same mechanism as the other queries.

---

## 10. Known Limitations & Technical Debt

| # | Area | Description |
|---|------|-------------|
| 1 | Permission set | `classAccesses` references old class names (`PartnerAgreementConsoleController`, `PartnerAgreementSearchController`) instead of `PartnerAgreementController`. Requires correction before deployment. |
| 2 | `openCoverage` naming | The catalog row action named `open_coverage` calls `openCoverage()` which actually opens the **Search** view (pre-filtered by agreement name), not the Coverage view. Method name is misleading. |
| 3 | Coverage banner | `hasActionRequiredAccounts` in the catalog view reads `coverageMetrics.needsAcceptance`, but `coverageMetrics` is only populated when the Coverage view is active. The banner will never appear in the Catalog view. |
| 4 | Catalog wire params | `getCatalogFromMetadata` is wired with fixed `searchText=''` and `statusFilter='ALL'`. The catalog has no UI for these filters, so they are filtered client-side. The `@wire` cannot be refreshed without a code change to make the params reactive. |
| 5 | Embedded search re-render | `agreementTypeFilter` changes from the parent do not trigger a re-search in the child because `@api` property setters do not invoke `executeSearch`. The child only reacts on first `CurrentPageReference` wire call when embedded. |
| 6 | Unique account count in bulk select | `_uniqueAccountCount` in `partnerAgreementSearch` counts distinct values of `accountName` (a string), not distinct `Account__c` IDs. Two accounts with identical names would be undercounted. |
| 7 | Re-acceptance modal | The "Send for Re-acceptance" modal shows a success toast on confirm, but does not call any Apex method — no data is written to Salesforce. |
| 8 | Coverage sort | The coverage datatable UI exposes column sorting, but `handleCoverageSort` does not trigger a re-fetch from Apex. Coverage results are always ordered by `Account__r.Name`. |
| 9 | `catalogCountByTypeId` security | Uses inline SOQL without `USER_MODE`, unlike all other query methods. Low risk (read-only, no user input) but inconsistent with the pattern. |

---

## 11. Extending the Application

### Adding a new agreement type

No code changes are required. In **Setup → Custom Metadata Types → Partner Agreement Type → Manage Records → New**:

1. Set **Label** — this is the display name in the catalog.
2. Set **PDF / Tenant ID (`Pdf_Id__c`)** — must match `Agreement_Type_Id__c` on any associated `Partner_Agreement__c` records.
3. Set **Version**, **Description**, **Status** (`Active`), and **Effective Date**.
4. Save.

The new type appears in the catalog on the next page load (wire cache expiry is handled by Salesforce).

### Adding a new field to the search results table

1. Add the field to `SEARCH_FIELDS` in `PartnerAgreementSelector`.
2. Map it in `toSearchRow` in `PartnerAgreementController`.
3. Add a column definition to `columns` in `partnerAgreementSearch.js`.
4. If sortable: add an entry to the `fieldMap` whitelist in `buildOrderBy` in `PartnerAgreementController`.

### Adding a new field to the coverage table

1. Add the field to `COVERAGE_FIELDS` in `PartnerAgreementSelector`.
2. Map it in `toCoverageRow` in `PartnerAgreementController`.
3. Add a column definition in `partnerAgreementConsole.js` (coverage columns section).

### Activating the Coverage view from the catalog

Currently `openCoverage` opens the Search view. To route the catalog row action to the Coverage view instead:

In `partnerAgreementConsole.js`, change `openCoverage` to call `navigateTabWithState` with `c__view=coverage` and `c__ckey=row.catalogKey`, mirroring the pattern in `buildNavState` for the coverage case.

---

## 12. Deployment Guide

### Prerequisites

- Salesforce CLI (`sf`) installed
- Authenticated to a target org: `sf org login web --alias <alias>`

### Deploy all metadata

```bash
sf project deploy start \
  --source-dir force-app \
  --target-org <alias> \
  --test-level RunLocalTests
```

### Deploy to a scratch org

```bash
# Create scratch org
sf org create scratch \
  --definition-file config/project-scratch-def.json \
  --alias pac-scratch \
  --duration-days 30

# Push source
sf project deploy start --target-org pac-scratch

# Assign permission set
sf org assign permset \
  --name Partner_Agreement_Admin \
  --target-org pac-scratch

# Open the org
sf org open --target-org pac-scratch
```

### Run Apex tests only

```bash
sf apex run test \
  --class-names PartnerAgreementControllerTest \
  --target-org <alias> \
  --result-format human \
  --code-coverage
```

### Post-deployment checklist

- [ ] Correct `classAccesses` in `Partner_Agreement_Admin` permission set to reference `PartnerAgreementController` (see Section 7 note)
- [ ] Assign `Partner_Agreement_Admin` permission set to relevant users
- [ ] Verify CMT records are visible in Setup → Custom Metadata Types → Partner Agreement Type
- [ ] Confirm `Partner_Agreement__c` records have `Agreement_Type_Id__c` populated matching CMT `Pdf_Id__c` values
