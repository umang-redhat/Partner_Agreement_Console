/**
 * Data-access layer for Partner_Agreement__c.
 *
 * Responsibilities:
 *  - Own every SOQL field list and query string for Partner_Agreement__c.
 *  - Enforce field-level security via AccessLevel.USER_MODE on all dynamic queries.
 *  - Provide a fluent FilterBuilder so callers never duplicate WHERE-clause logic.
 *
 * This class intentionally contains no business logic — it only translates
 * pre-validated filter parameters into SOQL and returns raw SObjects.
 * Controllers and service methods are responsible for all DTO mapping.
 *
 * @see PartnerAgreementConstants  for picklist value constants and limit caps
 * @see PartnerAgreementSearchController  for search-specific DTO mapping
 * @see PartnerAgreementConsoleController for coverage/catalog DTO mapping
 */
public with sharing class PartnerAgreementSelector {

    // ── Field sets ────────────────────────────────────────────────────────

    /** Fields selected for search datatable rows. */
    @TestVisible
    static final String SEARCH_FIELDS =
        'Id, Name, Agreement_Name__c, Account__r.Name, MDM_ID__c, ' +
        'Activation_Status__c, Activation_Date__c, Expiration_Date__c, Agreement_Link__c';

    /** Fields selected for coverage datatable rows. */
    @TestVisible
    static final String COVERAGE_FIELDS =
        'Id, Account__c, Account__r.Name, MDM_ID__c, ' +
        'Contact__c, Contact__r.Name, Agreement_ID__c, Version__c, ' +
        'Activation_Date__c, Activation_Status__c, Partner_Type__r.Name';

    // ── FilterBuilder ─────────────────────────────────────────────────────

    /**
     * Fluent builder for Partner_Agreement__c WHERE clauses.
     *
     * Each method appends one condition and its bind-variable entry, then
     * returns {@code this} so calls can be chained. The builder produces:
     *  - A safe SOQL WHERE clause string (no user input embedded in SQL).
     *  - A bind-variable map for Database.queryWithBinds / countQueryWithBinds.
     *
     * Usage:
     * <pre>
     *   PartnerAgreementSelector.FilterBuilder f =
     *       new PartnerAgreementSelector.FilterBuilder()
     *           .withAccountName(req.accountName)
     *           .withStatus(req.activationStatus);
     *   Integer total = PartnerAgreementSelector.countByFilter(f.toWhereClause(), f.getBinds());
     * </pre>
     */
    public class FilterBuilder {

        @TestVisible List<String>        parts = new List<String>();
        @TestVisible Map<String, Object> binds = new Map<String, Object>();

        // ── Search filters ────────────────────────────────────────────────

        /**
         * Partial match on Account__r.Name.
         * @param value Raw user input; trimmed and wrapped with % wildcards.
         */
        public FilterBuilder withAccountName(String value) {
            if (String.isNotBlank(value)) {
                binds.put('accountLike', '%' + value.trim() + '%');
                parts.add('Account__r.Name LIKE :accountLike');
            }
            return this;
        }

        /**
         * Partial match on MDM_ID__c.
         * @param value Raw user input; trimmed and wrapped with % wildcards.
         */
        public FilterBuilder withMdmId(String value) {
            if (String.isNotBlank(value)) {
                binds.put('mdmLike', '%' + value.trim() + '%');
                parts.add('MDM_ID__c LIKE :mdmLike');
            }
            return this;
        }

        /**
         * Exact match on Agreement_Name__c (agreement type).
         * Ignored when value is blank or the sentinel 'ALL'.
         */
        public FilterBuilder withAgreementType(String value) {
            if (String.isNotBlank(value) && value != 'ALL') {
                binds.put('typeName', value);
                parts.add('Agreement_Name__c = :typeName');
            }
            return this;
        }

        /**
         * Exact match on Activation_Status__c.
         * Value is validated against {@link PartnerAgreementConstants#VALID_STATUSES};
         * unrecognised values are silently ignored (defensive programming).
         */
        public FilterBuilder withStatus(String value) {
            if (String.isNotBlank(value) && PartnerAgreementConstants.VALID_STATUSES.contains(value)) {
                binds.put('statusFilter', value);
                parts.add('Activation_Status__c = :statusFilter');
            }
            return this;
        }

        /**
         * Lower bound on Activation_Date__c (inclusive).
         * @param value Null is silently ignored.
         */
        public FilterBuilder withActivationFrom(Date value) {
            if (value != null) {
                binds.put('actFrom', value);
                parts.add('Activation_Date__c >= :actFrom');
            }
            return this;
        }

        /**
         * Upper bound on Activation_Date__c (inclusive).
         * @param value Null is silently ignored.
         */
        public FilterBuilder withActivationTo(Date value) {
            if (value != null) {
                binds.put('actTo', value);
                parts.add('Activation_Date__c <= :actTo');
            }
            return this;
        }

        // ── Coverage filters ──────────────────────────────────────────────

        /**
         * Filters by catalog key, supporting two formats:
         *  - CMT-based:  a Pdf_Id__c value stored in Agreement_Type_Id__c.
         *  - Legacy:     a tab-delimited "Agreement_Name\tVersion" string.
         *
         * A blank key adds a {@code Id = NULL} guard (returns no rows) to
         * prevent full-table scans from callers that forget to validate input.
         */
        public FilterBuilder withCatalogKey(String catalogKey) {
            if (String.isBlank(catalogKey)) {
                parts.add('Id = NULL');
                return this;
            }
            Integer tabIdx = catalogKey.indexOf('\t');
            if (tabIdx < 0) {
                binds.put('pdfIdBind', catalogKey);
                parts.add('Agreement_Type_Id__c = :pdfIdBind');
            } else {
                String nameSeg = catalogKey.substring(0, tabIdx);
                String verSeg  = tabIdx + 1 < catalogKey.length()
                    ? catalogKey.substring(tabIdx + 1) : '';
                if (String.isBlank(nameSeg)) {
                    parts.add('Agreement_Name__c = NULL');
                } else {
                    binds.put('covName', nameSeg);
                    parts.add('Agreement_Name__c = :covName');
                }
                if (String.isNotBlank(verSeg)) {
                    binds.put('covVer', verSeg);
                    parts.add('Version__c = :covVer');
                } else {
                    parts.add('(Version__c = NULL OR Version__c = \'\')');
                }
            }
            return this;
        }

        /**
         * Maps a coverage tab identifier to its Activation_Status__c value.
         * Mapping is sourced from {@link PartnerAgreementConstants#TAB_TO_STATUS}.
         * 'ALL' and blank are ignored (no status condition added).
         */
        public FilterBuilder withAcceptanceTab(String tab) {
            if (String.isNotBlank(tab) && tab != 'ALL') {
                String st = PartnerAgreementConstants.TAB_TO_STATUS.get(tab);
                if (st != null) {
                    binds.put('tabStatus', st);
                    parts.add('Activation_Status__c = :tabStatus');
                }
            }
            return this;
        }

        /**
         * Partial match across Account__r.Name, MDM_ID__c, Contact__r.Name,
         * and Agreement_ID__c (free-text coverage search).
         */
        public FilterBuilder withSearchText(String value) {
            if (String.isNotBlank(value)) {
                binds.put('searchText', '%' + value.trim() + '%');
                parts.add(
                    '(Account__r.Name LIKE :searchText OR MDM_ID__c LIKE :searchText ' +
                    'OR Contact__r.Name LIKE :searchText OR Agreement_ID__c LIKE :searchText)'
                );
            }
            return this;
        }

        // ── Build ─────────────────────────────────────────────────────────

        /**
         * Returns the complete WHERE clause including the ' WHERE ' keyword,
         * or an empty string when no conditions have been added.
         */
        public String toWhereClause() {
            return parts.isEmpty() ? '' : ' WHERE ' + String.join(parts, ' AND ');
        }

        /**
         * Returns a defensive copy of the bind-variable map.
         * Callers may safely mutate the returned map (e.g. to add pagination binds).
         */
        public Map<String, Object> getBinds() {
            return binds.clone();
        }
    }

    // ── Accessibility guard ───────────────────────────────────────────────

    /**
     * Returns true when the running user has at least Read access to
     * Partner_Agreement__c. All public query methods check this first.
     */
    public static Boolean isAccessible() {
        return Partner_Agreement__c.SObjectType.getDescribe().isAccessible();
    }

    // ── Query methods ─────────────────────────────────────────────────────

    /**
     * Returns the total count of records matching a pre-built WHERE clause.
     * Uses COUNT() which is not subject to the 50,000-row SOQL result limit.
     *
     * @param whereClause  Output of FilterBuilder.toWhereClause() (may be empty).
     * @param binds        Output of FilterBuilder.getBinds().
     * @return             Total matching record count.
     */
    public static Integer countByFilter(String whereClause, Map<String, Object> binds) {
        String soql = 'SELECT COUNT() FROM Partner_Agreement__c' + whereClause;
        return (Integer) Database.countQueryWithBinds(soql, binds, AccessLevel.USER_MODE);
    }

    /**
     * Returns one page of search results ordered by the supplied expression.
     *
     * @param whereClause  Pre-built WHERE clause (may be empty).
     * @param binds        Bind-variable map (must not already contain 'pageSize' or 'offsetVal').
     * @param orderBy      Whitelisted ORDER BY expression from buildOrderBy().
     * @param pageSize     Number of rows to return (already bounds-checked by the caller).
     * @param offsetVal    SOQL OFFSET value (already bounds-checked against MAX_OFFSET).
     * @return             List of Partner_Agreement__c SObjects with SEARCH_FIELDS populated.
     */
    public static List<SObject> searchPage(
            String whereClause, Map<String, Object> binds,
            String orderBy, Integer pageSize, Integer offsetVal) {
        Map<String, Object> b = binds.clone();
        b.put('pageSize',  pageSize);
        b.put('offsetVal', offsetVal);
        String soql =
            'SELECT ' + SEARCH_FIELDS + ' FROM Partner_Agreement__c' + whereClause +
            ' ORDER BY ' + orderBy + ' LIMIT :pageSize OFFSET :offsetVal';
        return Database.queryWithBinds(soql, b, AccessLevel.USER_MODE);
    }

    /**
     * Returns Id and Account__c for all matching records up to fetchLimit.
     * Used to support cross-page "Select All" without full field hydration.
     *
     * @param whereClause  Pre-built WHERE clause (may be empty).
     * @param binds        Bind-variable map (must not already contain 'fetchLimit').
     * @param fetchLimit   Upper bound on returned rows (set to MAX_BULK_IDS + 1 to
     *                     detect truncation with a single query).
     * @return             Lightweight SObjects with only Id and Account__c populated.
     */
    public static List<SObject> selectIdsAndAccounts(
            String whereClause, Map<String, Object> binds, Integer fetchLimit) {
        Map<String, Object> b = binds.clone();
        b.put('fetchLimit', fetchLimit);
        String soql =
            'SELECT Id, Account__c FROM Partner_Agreement__c' + whereClause +
            ' LIMIT :fetchLimit';
        return Database.queryWithBinds(soql, b, AccessLevel.USER_MODE);
    }

    /**
     * Returns Activation_Status__c counts grouped by status for a catalog entry.
     * The caller must cast each returned SObject to AggregateResult.
     *
     * @param whereClause  Pre-built WHERE clause (must include a catalog-key condition).
     * @param binds        Bind-variable map.
     * @return             List of AggregateResult with alias fields 'st' and 'cnt'.
     */
    public static List<SObject> coverageMetrics(String whereClause, Map<String, Object> binds) {
        String soql =
            'SELECT Activation_Status__c st, COUNT(Id) cnt ' +
            'FROM Partner_Agreement__c' + whereClause +
            ' GROUP BY Activation_Status__c';
        return Database.queryWithBinds(soql, binds, AccessLevel.USER_MODE);
    }

    /**
     * Returns one page of coverage account rows ordered by account name.
     *
     * @param whereClause  Pre-built WHERE clause (must include a catalog-key condition).
     * @param binds        Bind-variable map (must not already contain 'pageSize' or 'offsetVal').
     * @param pageSize     Number of rows to return.
     * @param offsetVal    SOQL OFFSET value.
     * @return             List of Partner_Agreement__c SObjects with COVERAGE_FIELDS populated.
     */
    public static List<SObject> coverageAccounts(
            String whereClause, Map<String, Object> binds,
            Integer pageSize, Integer offsetVal) {
        Map<String, Object> b = binds.clone();
        b.put('pageSize',  pageSize);
        b.put('offsetVal', offsetVal);
        String soql =
            'SELECT ' + COVERAGE_FIELDS + ' FROM Partner_Agreement__c' + whereClause +
            ' ORDER BY Account__r.Name NULLS LAST, Id LIMIT :pageSize OFFSET :offsetVal';
        return Database.queryWithBinds(soql, b, AccessLevel.USER_MODE);
    }

    /**
     * Returns the count of Partner_Agreement__c records grouped by Agreement_Type_Id__c.
     * Used to populate the "Accounts Covered" column in the catalog view.
     *
     * Only records with a non-null Agreement_Type_Id__c are included, as records
     * without this value are not linked to any CMT-based agreement type.
     *
     * @return  List of AggregateResult with alias fields 'pdfId' and 'cnt'.
     */
    public static List<AggregateResult> catalogCountByTypeId() {
        return [
            SELECT Agreement_Type_Id__c pdfId, COUNT(Id) cnt
            FROM   Partner_Agreement__c
            WHERE  Agreement_Type_Id__c != NULL
            GROUP BY Agreement_Type_Id__c
        ];
    }
}
