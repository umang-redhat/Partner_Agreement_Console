/**
 * Tests for PartnerAgreementController.
 * Covers all six @AuraEnabled entry points:
 *   Catalog  — getCatalogFromMetadata
 *   Coverage — getCoverageMetrics, getCoverageAccounts
 *   Search   — getAgreementTypeOptions, searchAgreements, getAllAgreementIds
 */
@IsTest
private class PartnerAgreementControllerTest {

    @TestSetup
    static void setup() {
        Account a1 = new Account(Name = 'Acme Global');
        Account a2 = new Account(Name = 'Zenith Partners');
        insert new List<Account>{ a1, a2 };

        insert new List<Partner_Agreement__c>{
            new Partner_Agreement__c(
                Account__c           = a1.Id,
                Agreement_Name__c    = 'Code of Conduct',
                Agreement_ID__c      = 'COC-v1',
                Agreement_Type_Id__c = 'COC-v1',
                MDM_ID__c            = 'MDM-ACME-1',
                Activation_Status__c = 'Accepted',
                Activation_Date__c   = Date.today().addDays(-20)
            ),
            new Partner_Agreement__c(
                Account__c           = a1.Id,
                Agreement_Name__c    = 'MDF Agreement',
                Agreement_ID__c      = 'MDF-v1',
                Agreement_Type_Id__c = 'COC-v1',   // same type, second account record
                MDM_ID__c            = 'MDM-ACME-2',
                Activation_Status__c = 'Needs Acceptance',
                Activation_Date__c   = Date.today().addDays(-5)
            ),
            new Partner_Agreement__c(
                Account__c           = a2.Id,
                Agreement_Name__c    = 'Technology Alliance NDA',
                Agreement_ID__c      = 'NDA-v1',
                MDM_ID__c            = 'MDM-ZENITH-1',
                Activation_Status__c = 'Archived',
                Activation_Date__c   = Date.today().addYears(-1)
            )
        };
    }

    // ── Catalog ───────────────────────────────────────────────────────────

    @IsTest
    static void catalogReturnsMetadataRows() {
        Test.startTest();
        List<PartnerAgreementController.CatalogRow> rows =
            PartnerAgreementController.getCatalogFromMetadata(null, 'ALL');
        Test.stopTest();

        System.assertNotEquals(null, rows);
        System.assert(rows.size() >= 0, 'getCatalogFromMetadata must return a list.');
    }

    @IsTest
    static void catalogActiveFilterReturnsSubset() {
        Test.startTest();
        List<PartnerAgreementController.CatalogRow> activeOnly =
            PartnerAgreementController.getCatalogFromMetadata(null, 'Active');
        List<PartnerAgreementController.CatalogRow> allRows =
            PartnerAgreementController.getCatalogFromMetadata(null, 'ALL');
        Test.stopTest();

        System.assert(activeOnly.size() <= allRows.size(), 'Active filter should return a subset.');
    }

    // ── Coverage ──────────────────────────────────────────────────────────

    @IsTest
    static void coverageMetricsCountsCorrectly() {
        Test.startTest();
        PartnerAgreementController.CoverageMetrics m =
            PartnerAgreementController.getCoverageMetrics('COC-v1');
        Test.stopTest();

        System.assertEquals(2, m.totalAccounts,   'Should find both COC-v1 records.');
        System.assertEquals(1, m.accepted,         'One Accepted record.');
        System.assertEquals(1, m.needsAcceptance,  'One Needs Acceptance record.');
        System.assertEquals(0, m.pending);
        System.assertEquals(0, m.failed);
    }

    @IsTest
    static void coverageMetricsBlankKeyReturnsZero() {
        Test.startTest();
        PartnerAgreementController.CoverageMetrics m =
            PartnerAgreementController.getCoverageMetrics('');
        Test.stopTest();

        System.assertEquals(0, m.totalAccounts);
    }

    @IsTest
    static void coverageAccountsPaginatesCorrectly() {
        PartnerAgreementController.CoverageRequest req = new PartnerAgreementController.CoverageRequest();
        req.catalogKey    = 'COC-v1';
        req.acceptanceTab = 'ALL';
        req.pageSize      = 10;
        req.pageNumber    = 1;

        Test.startTest();
        PartnerAgreementController.CoverageResult res =
            PartnerAgreementController.getCoverageAccounts(req);
        Test.stopTest();

        System.assertEquals(2, res.totalCount);
        System.assertEquals(2, res.rows.size());
    }

    @IsTest
    static void coverageAccountsTabFilterReturnsAcceptedOnly() {
        PartnerAgreementController.CoverageRequest req = new PartnerAgreementController.CoverageRequest();
        req.catalogKey    = 'COC-v1';
        req.acceptanceTab = 'ACCEPTED';
        req.pageSize      = 10;
        req.pageNumber    = 1;

        Test.startTest();
        PartnerAgreementController.CoverageResult res =
            PartnerAgreementController.getCoverageAccounts(req);
        Test.stopTest();

        System.assertEquals(1, res.totalCount);
        System.assertEquals('Accepted', res.rows[0].accountStatusLabel);
    }

    @IsTest
    static void coverageAccountsNullRequestReturnsEmpty() {
        Test.startTest();
        PartnerAgreementController.CoverageResult res =
            PartnerAgreementController.getCoverageAccounts(null);
        Test.stopTest();

        System.assertEquals(0, res.totalCount);
        System.assert(res.rows.isEmpty());
    }

    // ── Search ────────────────────────────────────────────────────────────

    @IsTest
    static void typeOptionsAreReturned() {
        Test.startTest();
        List<PartnerAgreementController.TypeOption> opts =
            PartnerAgreementController.getAgreementTypeOptions();
        Test.stopTest();

        System.assertNotEquals(null, opts);
        System.assert(opts.size() > 0, 'Active CMT records should produce type options.');
        for (PartnerAgreementController.TypeOption o : opts) {
            System.assertNotEquals(o.label, o.value,
                'Option value must be a unique key (Pdf_Id), not the display label.');
        }
    }

    @IsTest
    static void searchFiltersByAgreementTypeKey() {
        PartnerAgreementController.SearchRequest req = blankSearchReq();
        req.agreementTypeKey  = 'COC-v1';
        req.agreementTypeName = 'Code of Conduct';

        Test.startTest();
        PartnerAgreementController.SearchResult res =
            PartnerAgreementController.searchAgreements(toJson(req));
        Test.stopTest();

        System.assertEquals(2, res.totalCount, 'COC-v1 key should match both keyed records.');
    }

    @IsTest
    static void searchLegacyFallbackMatchesBlankTypeIdByName() {
        PartnerAgreementController.SearchRequest req = blankSearchReq();
        req.agreementTypeKey  = 'NDA-v1';
        req.agreementTypeName = 'Technology Alliance NDA';

        Test.startTest();
        PartnerAgreementController.SearchResult res =
            PartnerAgreementController.searchAgreements(toJson(req));
        Test.stopTest();

        System.assertEquals(1, res.totalCount, 'Legacy record without Agreement_Type_Id__c should match by name.');
        System.assertEquals('Technology Alliance NDA', res.rows[0].agreementName);
    }

    @IsTest
    static void searchSameLabelDifferentKeyDoesNotCrossMatch() {
        Account a1 = [SELECT Id FROM Account WHERE Name = 'Acme Global' LIMIT 1];
        insert new Partner_Agreement__c(
            Account__c           = a1.Id,
            Agreement_Name__c    = 'Code of Conduct',
            Agreement_Type_Id__c = 'OTHER-v1',
            Agreement_ID__c      = 'OTHER-v1',
            MDM_ID__c            = 'MDM-OTHER-1',
            Activation_Status__c = 'Pending',
            Activation_Date__c   = Date.today()
        );

        PartnerAgreementController.SearchRequest req = blankSearchReq();
        req.agreementTypeKey  = 'COC-v1';
        req.agreementTypeName = 'Code of Conduct';

        Test.startTest();
        PartnerAgreementController.SearchResult res =
            PartnerAgreementController.searchAgreements(toJson(req));
        Test.stopTest();

        System.assertEquals(2, res.totalCount,
            'Filter by COC-v1 must not include records keyed to OTHER-v1 even when labels match.');
        for (PartnerAgreementController.SearchRow row : res.rows) {
            System.assertNotEquals('MDM-OTHER-1', row.mdmId);
        }
    }

    @IsTest
    static void searchFiltersByAccountAndPaginates() {
        PartnerAgreementController.SearchRequest req = blankSearchReq();
        req.accountName = 'Acme';
        req.pageSize    = 1;

        Test.startTest();
        PartnerAgreementController.SearchResult page1 =
            PartnerAgreementController.searchAgreements(toJson(req));
        req.pageNumber = 2;
        PartnerAgreementController.SearchResult page2 =
            PartnerAgreementController.searchAgreements(toJson(req));
        Test.stopTest();

        System.assertEquals(2, page1.totalCount, 'Acme has two test records.');
        System.assertEquals(1, page1.rows.size());
        System.assertEquals(1, page2.rows.size());
        System.assertNotEquals(page1.rows[0].agreementId, page2.rows[0].agreementId);
    }

    @IsTest
    static void searchFiltersByMdmAndDateRange() {
        PartnerAgreementController.SearchRequest req = blankSearchReq();
        req.mdmId              = 'ACME-2';
        req.activationDateFrom = Date.today().addDays(-10);
        req.activationDateTo   = Date.today();

        Test.startTest();
        PartnerAgreementController.SearchResult res =
            PartnerAgreementController.searchAgreements(toJson(req));
        Test.stopTest();

        System.assertEquals(1, res.totalCount);
        System.assertEquals('MDM-ACME-2', res.rows[0].mdmId);
    }

    @IsTest
    static void searchNoFiltersReturnsAll() {
        Test.startTest();
        PartnerAgreementController.SearchResult res =
            PartnerAgreementController.searchAgreements(toJson(blankSearchReq()));
        Test.stopTest();

        System.assertEquals(3, res.totalCount);
        System.assert(!res.isPageCapped);
    }

    @IsTest
    static void searchInvalidJsonThrows() {
        Boolean threw = false;
        Test.startTest();
        try {
            PartnerAgreementController.searchAgreements('NOT_JSON');
        } catch (AuraHandledException e) {
            threw = true;
        }
        Test.stopTest();

        System.assert(threw, 'Malformed JSON must throw AuraHandledException.');
    }

    @IsTest
    static void getAllIdsReturnsMatchingIdsAndAccountCount() {
        PartnerAgreementController.SearchRequest req = blankSearchReq();
        req.accountName = 'Acme';

        Test.startTest();
        PartnerAgreementController.AllIdsResult result =
            PartnerAgreementController.getAllAgreementIds(toJson(req));
        Test.stopTest();

        System.assertEquals(2, result.ids.size(), 'Two Acme records.');
        System.assertEquals(1, result.uniqueAccountCount, 'Both belong to one account.');
        System.assert(!result.isTruncated);
    }

    @IsTest
    static void getAllIdsNoFiltersSelectsAll() {
        Test.startTest();
        PartnerAgreementController.AllIdsResult result =
            PartnerAgreementController.getAllAgreementIds(toJson(blankSearchReq()));
        Test.stopTest();

        System.assertEquals(3, result.ids.size());
        System.assertEquals(2, result.uniqueAccountCount, 'Two distinct accounts.');
        System.assert(!result.isTruncated);
    }

    // ── Utilities ─────────────────────────────────────────────────────────

    private static PartnerAgreementController.SearchRequest blankSearchReq() {
        PartnerAgreementController.SearchRequest r = new PartnerAgreementController.SearchRequest();
        r.pageSize      = 10;
        r.pageNumber    = 1;
        r.sortField     = 'activationDate';
        r.sortDirection = 'desc';
        return r;
    }

    private static String toJson(PartnerAgreementController.SearchRequest req) {
        return JSON.serialize(req);
    }
}
