/**
 * Unified AuraEnabled controller for the Partner Agreement feature.
 *
 * Serves two Lightning Web Components:
 *  - partnerAgreementConsole  (catalog view + coverage drilldown)
 *  - partnerAgreementSearch   (embedded search / re-acceptance)
 *
 * This class is a thin facade: it owns DTOs, input validation, and DTO mapping.
 * All SOQL is delegated to {@link PartnerAgreementSelector}.
 * All constants (picklist values, limits) live in {@link PartnerAgreementConstants}.
 *
 * JSON deserialisation is used for search parameters instead of typed @AuraEnabled
 * parameters to work around the Salesforce platform bug where inner-class fields
 * arrive as NULL when passed as complex types from a Lightning Web Component.
 */
public with sharing class PartnerAgreementController {

    // ── DTOs — Catalog / Coverage (partnerAgreementConsole LWC) ──────────

    /** One row in the CMT-backed agreement-type catalog. */
    public class CatalogRow {
        @AuraEnabled public String  catalogKey;
        @AuraEnabled public String  agreementName;
        @AuraEnabled public String  version;
        @AuraEnabled public String  description;
        @AuraEnabled public String  displayStatus;
        @AuraEnabled public String  statusBadgeClass;
        @AuraEnabled public Integer accountCount;
        @AuraEnabled public String  accountsCoveredLabel;
        @AuraEnabled public Date    createdDateOnly;
    }

    /** Status breakdown for one agreement type's accounts. */
    public class CoverageMetrics {
        @AuraEnabled public Integer totalAccounts;
        @AuraEnabled public Integer accepted;
        @AuraEnabled public Integer needsAcceptance;
        @AuraEnabled public Integer pending;
        @AuraEnabled public Integer failed;
    }

    /** Pagination request for the coverage datatable. */
    public class CoverageRequest {
        @AuraEnabled public String  catalogKey;
        @AuraEnabled public String  acceptanceTab;
        @AuraEnabled public String  searchText;
        @AuraEnabled public Integer pageSize;
        @AuraEnabled public Integer pageNumber;
    }

    /** One partner-account row in the coverage datatable. */
    public class CoverageAccountRow {
        @AuraEnabled public Id      agreementId;
        @AuraEnabled public Id      accountId;
        @AuraEnabled public String  accountName;
        @AuraEnabled public String  mdmId;
        @AuraEnabled public String  signedByName;
        @AuraEnabled public String  agreementIdExternal;
        @AuraEnabled public String  version;
        @AuraEnabled public Date    acceptanceDate;
        @AuraEnabled public String  partnerTypeName;
        @AuraEnabled public String  accountStatusLabel;
        @AuraEnabled public String  accountStatusBadgeClass;
    }

    /** Paginated response for the coverage datatable. */
    public class CoverageResult {
        @AuraEnabled public List<CoverageAccountRow> rows;
        @AuraEnabled public Integer                  totalCount;
    }

    // ── DTOs — Search / Re-acceptance (partnerAgreementSearch LWC) ───────

    /** Agreement-type option for the filter combobox. */
    public class TypeOption {
        @AuraEnabled public String label;
        @AuraEnabled public String value;
    }

    /** Input parameters deserialised from the LWC search request JSON. */
    public class SearchRequest {
        @AuraEnabled public String  accountName;
        @AuraEnabled public String  mdmId;
        @AuraEnabled public String  agreementTypeName;
        @AuraEnabled public String  activationStatus;
        @AuraEnabled public Date    activationDateFrom;
        @AuraEnabled public Date    activationDateTo;
        @AuraEnabled public Integer pageSize;
        @AuraEnabled public Integer pageNumber;
        @AuraEnabled public String  sortField;
        @AuraEnabled public String  sortDirection;
    }

    /** One datatable row returned to the search LWC. */
    public class SearchRow {
        @AuraEnabled public Id     agreementId;
        @AuraEnabled public String agreementNumber;
        @AuraEnabled public String agreementName;
        @AuraEnabled public String accountName;
        @AuraEnabled public String mdmId;
        @AuraEnabled public String activationStatus;
        @AuraEnabled public Date   activationDate;
        @AuraEnabled public Date   expirationDate;
        @AuraEnabled public String agreementLink;
    }

    /**
     * Paginated search result.
     * {@code isPageCapped} is true when OFFSET would exceed
     * {@link PartnerAgreementConstants#MAX_OFFSET} (platform limit = 2,000 rows).
     */
    public class SearchResult {
        @AuraEnabled public List<SearchRow> rows;
        @AuraEnabled public Integer         totalCount;
        @AuraEnabled public Boolean         isPageCapped;
    }

    /**
     * Result of {@link #getAllAgreementIds}.
     * {@code isTruncated} is true when the filtered set exceeds
     * {@link PartnerAgreementConstants#MAX_BULK_IDS} (50,000 records).
     */
    public class AllIdsResult {
        @AuraEnabled public List<Id> ids;
        @AuraEnabled public Integer  uniqueAccountCount;
        @AuraEnabled public Boolean  isTruncated;
    }

    // ── Public API — Catalog (partnerAgreementConsole LWC) ───────────────

    /**
     * Returns the agreement-type catalog from Partner_Agreement_Type__mdt.
     * Each CMT record is augmented with the live count of linked
     * Partner_Agreement__c records matched via Agreement_Type_Id__c = Pdf_Id__c.
     *
     * @param searchText   Free-text filter on label, version, or description.
     * @param statusFilter Lifecycle filter: Active | Deprecated | Draft | ALL.
     * @return             Filtered catalog rows (sorted client-side for efficiency).
     */
    @AuraEnabled(cacheable=true)
    public static List<CatalogRow> getCatalogFromMetadata(String searchText, String statusFilter) {
        List<Partner_Agreement_Type__mdt> cmtList = [
            SELECT Label, Version__c, Description__c, Status__c, Effective_Date__c, Pdf_Id__c
            FROM   Partner_Agreement_Type__mdt
            ORDER BY Label, Version__c NULLS LAST
        ];

        Map<String, Integer> countByKey = new Map<String, Integer>();
        if (PartnerAgreementSelector.isAccessible()) {
            for (AggregateResult ar : PartnerAgreementSelector.catalogCountByTypeId()) {
                String k = (String) ar.get('pdfId');
                if (String.isNotBlank(k)) {
                    countByKey.put(k, ((Decimal) ar.get('cnt')).intValue());
                }
            }
        }

        String  searchLower = String.isBlank(searchText) ? null : searchText.trim().toLowerCase();
        Boolean applyStatus = String.isNotBlank(statusFilter) && statusFilter != 'ALL';

        List<CatalogRow> out = new List<CatalogRow>();
        for (Partner_Agreement_Type__mdt cmt : cmtList) {
            if (applyStatus && cmt.Status__c != statusFilter) { continue; }
            if (!matchesSearch(cmt, searchLower))              { continue; }
            out.add(toCatalogRow(cmt, countByKey));
        }
        return out;
    }

    // ── Public API — Coverage (partnerAgreementConsole LWC) ──────────────

    /**
     * Returns status counts for all accounts linked to a single agreement type.
     * Uses GROUP BY to avoid iterating over large record sets.
     *
     * @param catalogKey  Pdf_Id__c of the Partner_Agreement_Type__mdt record.
     * @return            {@link CoverageMetrics} with counts per status bucket.
     */
    @AuraEnabled
    public static CoverageMetrics getCoverageMetrics(String catalogKey) {
        CoverageMetrics m = emptyCoverageMetrics();
        if (!PartnerAgreementSelector.isAccessible() || String.isBlank(catalogKey)) { return m; }

        PartnerAgreementSelector.FilterBuilder f =
            new PartnerAgreementSelector.FilterBuilder().withCatalogKey(catalogKey);

        for (SObject s : PartnerAgreementSelector.coverageMetrics(f.toWhereClause(), f.getBinds())) {
            AggregateResult ar = (AggregateResult) s;
            String  st         = (String)  ar.get('st');
            Integer cnt        = ((Decimal) ar.get('cnt')).intValue();
            m.totalAccounts   += cnt;
            if      (st == PartnerAgreementConstants.STATUS_ACCEPTED)         { m.accepted        += cnt; }
            else if (st == PartnerAgreementConstants.STATUS_NEEDS_ACCEPTANCE) { m.needsAcceptance += cnt; }
            else if (st == PartnerAgreementConstants.STATUS_PENDING)          { m.pending         += cnt; }
            else if (st == PartnerAgreementConstants.STATUS_FAILED)           { m.failed          += cnt; }
        }
        return m;
    }

    /**
     * Returns a paginated list of partner-account rows for the coverage view.
     * Pagination is capped at OFFSET {@link PartnerAgreementConstants#MAX_OFFSET};
     * for larger sets, use the embedded Partner Agreement Search.
     *
     * @param req  {@link CoverageRequest} with catalogKey, tab, searchText, and page info.
     * @return     {@link CoverageResult} with rows and totalCount.
     */
    @AuraEnabled
    public static CoverageResult getCoverageAccounts(CoverageRequest req) {
        CoverageResult res = new CoverageResult();
        res.rows       = new List<CoverageAccountRow>();
        res.totalCount = 0;

        if (req == null || !PartnerAgreementSelector.isAccessible() || String.isBlank(req.catalogKey)) {
            return res;
        }

        Integer pageSize  = normalisedPageSize(req.pageSize);
        Integer offsetVal = Math.min(
            (Math.max(1, req.pageNumber == null ? 1 : req.pageNumber) - 1) * pageSize,
            PartnerAgreementConstants.MAX_OFFSET
        );

        PartnerAgreementSelector.FilterBuilder f =
            new PartnerAgreementSelector.FilterBuilder()
                .withCatalogKey(req.catalogKey)
                .withAcceptanceTab(req.acceptanceTab)
                .withSearchText(req.searchText);

        String whereClause = f.toWhereClause();
        Map<String, Object> binds = f.getBinds();

        res.totalCount = PartnerAgreementSelector.countByFilter(whereClause, binds);
        for (SObject r : PartnerAgreementSelector.coverageAccounts(whereClause, binds, pageSize, offsetVal)) {
            res.rows.add(toCoverageRow((Partner_Agreement__c) r));
        }
        return res;
    }

    // ── Public API — Search (partnerAgreementSearch LWC) ─────────────────

    /**
     * Returns active agreement types from Partner_Agreement_Type__mdt.
     * Cached so the LWC wire adapter avoids redundant server round-trips.
     *
     * @return  Alphabetically sorted list of label/value pairs.
     */
    @AuraEnabled(cacheable=true)
    public static List<TypeOption> getAgreementTypeOptions() {
        List<TypeOption> out = new List<TypeOption>();
        for (Partner_Agreement_Type__mdt cmt : [
            SELECT Label
            FROM   Partner_Agreement_Type__mdt
            WHERE  Status__c = 'Active' OR Status__c = NULL
            ORDER BY Label
            LIMIT 500
        ]) {
            TypeOption o = new TypeOption();
            o.label = cmt.Label;
            o.value = cmt.Label;
            out.add(o);
        }
        return out;
    }

    /**
     * Returns a paginated, sorted page of Partner_Agreement__c records.
     *
     * @param reqJson  JSON-serialized {@link SearchRequest}.
     * @return         {@link SearchResult} with rows, totalCount, and isPageCapped.
     * @throws AuraHandledException when reqJson is malformed.
     */
    @AuraEnabled
    public static SearchResult searchAgreements(String reqJson) {
        SearchResult res = new SearchResult();
        res.rows         = new List<SearchRow>();
        res.totalCount   = 0;
        res.isPageCapped = false;

        if (!PartnerAgreementSelector.isAccessible()) { return res; }

        SearchRequest req = deserialise(reqJson);

        Integer pageSize   = normalisedPageSize(req.pageSize);
        Integer pageNumber = Math.max(1, req.pageNumber == null ? 1 : req.pageNumber);
        Integer offsetVal  = (pageNumber - 1) * pageSize;

        if (offsetVal > PartnerAgreementConstants.MAX_OFFSET) {
            offsetVal        = PartnerAgreementConstants.MAX_OFFSET;
            res.isPageCapped = true;
        }

        PartnerAgreementSelector.FilterBuilder f = buildSearchFilter(req);
        String whereClause = f.toWhereClause();
        Map<String, Object> binds = f.getBinds();

        res.totalCount = PartnerAgreementSelector.countByFilter(whereClause, binds);
        for (SObject rec : PartnerAgreementSelector.searchPage(whereClause, binds, buildOrderBy(req.sortField, req.sortDirection), pageSize, offsetVal)) {
            res.rows.add(toSearchRow(rec));
        }
        return res;
    }

    /**
     * Returns IDs and unique-account count for all records matching the current filters.
     * Used by the "Select All Results" re-acceptance action.
     *
     * Capped at {@link PartnerAgreementConstants#MAX_BULK_IDS} to stay within the
     * synchronous SOQL row governor limit. When {@code isTruncated} is true, users
     * should apply tighter filters before selecting all.
     *
     * @param reqJson  JSON-serialized {@link SearchRequest} (pagination fields ignored).
     * @return         {@link AllIdsResult} with ids, uniqueAccountCount, and isTruncated.
     */
    @AuraEnabled
    public static AllIdsResult getAllAgreementIds(String reqJson) {
        AllIdsResult result       = new AllIdsResult();
        result.ids                = new List<Id>();
        result.uniqueAccountCount = 0;
        result.isTruncated        = false;

        if (!PartnerAgreementSelector.isAccessible()) { return result; }

        SearchRequest req;
        try {
            req = deserialise(reqJson);
        } catch (AuraHandledException e) {
            return result;
        }

        PartnerAgreementSelector.FilterBuilder f = buildSearchFilter(req);
        // Fetch one extra record to detect truncation without a separate COUNT round-trip
        Integer fetchLimit = PartnerAgreementConstants.MAX_BULK_IDS + 1;
        List<SObject> raw = PartnerAgreementSelector.selectIdsAndAccounts(f.toWhereClause(), f.getBinds(), fetchLimit);

        Set<Id> accountIds = new Set<Id>();
        for (SObject rec : raw) {
            if (result.ids.size() >= PartnerAgreementConstants.MAX_BULK_IDS) {
                result.isTruncated = true;
                break;
            }
            result.ids.add((Id) rec.get('Id'));
            Id acctId = (Id) rec.get('Account__c');
            if (acctId != null) { accountIds.add(acctId); }
        }
        result.uniqueAccountCount = accountIds.size();
        return result;
    }

    // ── Private helpers ───────────────────────────────────────────────────

    /** Deserialises the JSON request; throws a user-friendly error on bad input. */
    private static SearchRequest deserialise(String reqJson) {
        try {
            SearchRequest req = (SearchRequest) JSON.deserialize(reqJson, SearchRequest.class);
            if (req == null) { throw new AuraHandledException('Request must not be null.'); }
            return req;
        } catch (JSONException e) {
            throw new AuraHandledException('Invalid search parameters: ' + e.getMessage());
        }
    }

    /**
     * Builds a FilterBuilder from a SearchRequest.
     * Shared by searchAgreements and getAllAgreementIds so both always apply
     * identical WHERE conditions for the same request.
     */
    private static PartnerAgreementSelector.FilterBuilder buildSearchFilter(SearchRequest req) {
        return new PartnerAgreementSelector.FilterBuilder()
            .withAccountName(req.accountName)
            .withMdmId(req.mdmId)
            .withAgreementType(req.agreementTypeName)
            .withStatus(req.activationStatus)
            .withActivationFrom(req.activationDateFrom)
            .withActivationTo(req.activationDateTo);
    }

    /**
     * Returns true when the CMT record contains the search term in any visible text field.
     */
    private static Boolean matchesSearch(Partner_Agreement_Type__mdt cmt, String searchLower) {
        if (searchLower == null) { return true; }
        return (cmt.Label          != null && cmt.Label.toLowerCase().contains(searchLower))
            || (cmt.Version__c     != null && cmt.Version__c.toLowerCase().contains(searchLower))
            || (cmt.Description__c != null && cmt.Description__c.toLowerCase().contains(searchLower));
    }

    /** Maps one CMT record to a CatalogRow DTO. */
    private static CatalogRow toCatalogRow(
            Partner_Agreement_Type__mdt cmt, Map<String, Integer> countByKey) {
        String  pdfId  = String.isBlank(cmt.Pdf_Id__c)
            ? legacyCatalogKey(cmt.Label, cmt.Version__c) : cmt.Pdf_Id__c;
        Integer cnt    = countByKey.containsKey(pdfId) ? countByKey.get(pdfId) : 0;
        CatalogRow row = new CatalogRow();
        row.catalogKey           = pdfId;
        row.agreementName        = cmt.Label;
        row.version              = cmt.Version__c;
        row.description          = cmt.Description__c;
        row.displayStatus        = String.isBlank(cmt.Status__c) ? PartnerAgreementConstants.STATUS_ACCEPTED : cmt.Status__c;
        row.statusBadgeClass     = '';
        row.accountCount         = cnt;
        row.accountsCoveredLabel = cnt + ' account' + (cnt == 1 ? '' : 's');
        row.createdDateOnly      = cmt.Effective_Date__c;
        return row;
    }

    /** Maps a Partner_Agreement__c SObject (COVERAGE_FIELDS) to a CoverageAccountRow DTO. */
    private static CoverageAccountRow toCoverageRow(Partner_Agreement__c pa) {
        CoverageAccountRow row  = new CoverageAccountRow();
        row.agreementId         = pa.Id;
        row.accountId           = pa.Account__c;
        row.accountName         = relName(pa, 'Account__r');
        row.mdmId               = pa.MDM_ID__c;
        row.signedByName        = relName(pa, 'Contact__r');
        row.agreementIdExternal = pa.Agreement_ID__c;
        row.version             = pa.Version__c;
        row.acceptanceDate      = pa.Activation_Date__c;
        row.partnerTypeName     = relName(pa, 'Partner_Type__r');
        row.accountStatusLabel  = statusLabel(pa.Activation_Status__c);
        row.accountStatusBadgeClass =
            'pa-status-cell slds-badge agreement-badge agreement-badge--' +
            badgeSuffix(row.accountStatusLabel);
        return row;
    }

    /** Maps a Partner_Agreement__c SObject (SEARCH_FIELDS) to a SearchRow DTO. */
    private static SearchRow toSearchRow(SObject rec) {
        SearchRow row        = new SearchRow();
        row.agreementId      = (Id)     rec.get('Id');
        row.agreementNumber  = (String) rec.get('Name');
        row.agreementName    = (String) rec.get('Agreement_Name__c');
        row.mdmId            = (String) rec.get('MDM_ID__c');
        row.activationStatus = (String) rec.get('Activation_Status__c');
        row.activationDate   = (Date)   rec.get('Activation_Date__c');
        row.expirationDate   = (Date)   rec.get('Expiration_Date__c');
        row.agreementLink    = (String) rec.get('Agreement_Link__c');
        SObject acct         = rec.getSObject('Account__r');
        row.accountName      = acct == null ? null : (String) acct.get('Name');
        return row;
    }

    /** Null-safe Name getter for a relationship field. */
    private static String relName(SObject sobj, String relationship) {
        SObject rel = sobj.getSObject(relationship);
        return rel == null ? null : (String) rel.get('Name');
    }

    /** Maps Activation_Status__c to its display label; unrecognised values fall back to 'Pending'. */
    private static String statusLabel(String st) {
        if (st == PartnerAgreementConstants.STATUS_ACCEPTED)         { return 'Accepted'; }
        if (st == PartnerAgreementConstants.STATUS_NEEDS_ACCEPTANCE) { return 'Needs Acceptance'; }
        if (st == PartnerAgreementConstants.STATUS_FAILED)           { return 'Failed'; }
        return 'Pending';
    }

    /** Returns the SLDS badge modifier for a display status string. */
    private static String badgeSuffix(String displayStatus) {
        if (displayStatus == 'Accepted')         { return 'success'; }
        if (displayStatus == 'Needs Acceptance') { return 'warning'; }
        if (displayStatus == 'Failed')           { return 'error';   }
        return 'pending';
    }

    /**
     * Returns a safe ORDER BY expression from the LWC column fieldName.
     * Only whitelisted API names are accepted; unrecognised values fall back to
     * LastModifiedDate DESC so the freshest records always appear first.
     */
    private static String buildOrderBy(String sortField, String sortDirection) {
        String fieldExpr;
        switch on sortField {
            when 'agreementNumber'  { fieldExpr = 'Name'; }
            when 'agreementName'    { fieldExpr = 'Agreement_Name__c'; }
            when 'accountName'      { fieldExpr = 'Account__r.Name'; }
            when 'mdmId'            { fieldExpr = 'MDM_ID__c'; }
            when 'agreementLink'    { fieldExpr = 'Agreement_Link__c'; }
            when 'activationStatus' { fieldExpr = 'Activation_Status__c'; }
            when 'activationDate'   { fieldExpr = 'Activation_Date__c'; }
            when 'expirationDate'   { fieldExpr = 'Expiration_Date__c'; }
            when else               { fieldExpr = 'LastModifiedDate'; }
        }
        String dir = (sortDirection != null && sortDirection.equalsIgnoreCase('asc')) ? 'ASC' : 'DESC';
        return fieldExpr + ' ' + dir + ' NULLS LAST, Name';
    }

    /** Returns pageSize clamped to [1, MAX_PAGE_SIZE], defaulting to DEFAULT_PAGE_SIZE. */
    private static Integer normalisedPageSize(Integer requested) {
        Integer ps = requested == null ? PartnerAgreementConstants.DEFAULT_PAGE_SIZE : requested;
        return Math.max(1, Math.min(ps, PartnerAgreementConstants.MAX_PAGE_SIZE));
    }

    /** Returns a zeroed-out CoverageMetrics instance. */
    private static CoverageMetrics emptyCoverageMetrics() {
        CoverageMetrics m  = new CoverageMetrics();
        m.totalAccounts    = 0;
        m.accepted         = 0;
        m.needsAcceptance  = 0;
        m.pending          = 0;
        m.failed           = 0;
        return m;
    }

    /** Legacy tab-delimited catalog key for CMT records without a Pdf_Id__c value. */
    private static String legacyCatalogKey(String name, String version) {
        return (name == null ? '' : name) + '\t' + (version == null ? '' : version);
    }
}
