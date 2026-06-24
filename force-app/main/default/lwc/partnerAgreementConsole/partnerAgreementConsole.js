import { LightningElement, wire, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { CurrentPageReference, NavigationMixin } from 'lightning/navigation';
import getCatalogFromMetadata from '@salesforce/apex/PartnerAgreementController.getCatalogFromMetadata';
import getCoverageMetrics from '@salesforce/apex/PartnerAgreementController.getCoverageMetrics';
import getCoverageAccounts from '@salesforce/apex/PartnerAgreementController.getCoverageAccounts';

const VIEW_CATALOG  = 'catalog';
const VIEW_COVERAGE = 'coverage';
const VIEW_SEARCH   = 'search';
const TAB_API       = 'Partner_Agreement_Console';

const CATALOG_COLUMNS = [
    {
        key: 'agreementName',
        label: 'AGREEMENT TYPE',
        type: 'button',
        fieldName: 'agreementName',
        typeAttributes: { label: { fieldName: 'agreementName' }, name: 'open_coverage', variant: 'base' },
        wrapText: true,
        sortable: true,
    },
    { key: 'version',         label: 'VERSION',         fieldName: 'version',         type: 'text', sortable: true },
    { key: 'description',     label: 'DESCRIPTION',     fieldName: 'description',     type: 'text', wrapText: true, initialWidth: 320 },
    { key: 'displayStatus',   label: 'STATUS',           fieldName: 'displayStatus',   type: 'text', sortable: true },
    { key: 'createdDateOnly', label: 'EFFECTIVE DATE',   fieldName: 'createdDateOnly', type: 'date', sortable: true },
    {
        key: 'accountsCovered',
        label: 'ACCOUNTS COVERED',
        type: 'button',
        fieldName: 'accountCount',
        typeAttributes: { label: { fieldName: 'accountsCoveredLabel' }, name: 'open_coverage', variant: 'base' },
        sortable: true,
    },
];

export default class PartnerAgreementConsole extends NavigationMixin(LightningElement) {

    // ── View state ──────────────────────────────────────────────────────────
    @track view = VIEW_CATALOG;

    // ── Catalog state ───────────────────────────────────────────────────────
    @track catalogSortField     = 'agreementName';
    @track catalogSortDirection = 'asc';
    catalogRows    = [];
    catalogLoading = true;
    catalogError;

    // ── Coverage state ──────────────────────────────────────────────────────
    @track coverageCatalogKey = '';
    coverageDisplayTitle = '';
    coverageVersionLabel = '';
    coverageMetrics = { totalAccounts: 0, accepted: 0, needsAcceptance: 0, pending: 0, failed: 0 };
    @track coverageTab  = 'ALL';
    @track coverageSearch = '';
    coverageRows         = [];
    coverageTotal        = 0;
    coveragePage         = 1;
    coveragePageSize     = 9;
    coverageLoading      = false;
    coverageError;
    coverageSelectedRows = [];
    coverageTableKey     = 0;

    // ── Embedded search state ───────────────────────────────────────────────
    @track searchAgreementTypeFilter = null;
    @track searchAgreementTypeLabel = null;
    searchEmbedded = true;

    hasPageRefInitialized = false;

    // ── Lifecycle ───────────────────────────────────────────────────────────
    @wire(CurrentPageReference)
    setPageRef(pageRef) {
        if (this.hasPageRefInitialized) return;
        this.hasPageRefInitialized = true;
        const s = (pageRef && pageRef.state) ? pageRef.state : {};
        if (s.c__view === VIEW_COVERAGE && s.c__ckey) {
            try { this.coverageCatalogKey = decodeURIComponent(s.c__ckey); }
            catch (e) { this.coverageCatalogKey = s.c__ckey; }
            this.coverageDisplayTitle = s.c__title    || 'Partner agreement';
            this.coverageVersionLabel = s.c__subtitle || '';
            this.view         = VIEW_COVERAGE;
            this.coverageTab  = s.c__tab || 'ALL';
            this.coveragePage = 1;
            this.loadCoverageData();
        } else if (s.c__view === VIEW_SEARCH) {
            this.view = VIEW_SEARCH;
            try { this.searchAgreementTypeFilter = s.c__agreementType ? decodeURIComponent(s.c__agreementType) : null; }
            catch (e) { this.searchAgreementTypeFilter = s.c__agreementType || null; }
        } else {
            this.view = VIEW_CATALOG;
        }
    }

    @wire(getCatalogFromMetadata, { searchText: '', statusFilter: 'ALL' })
    wiredCatalog({ data, error }) {
        this.catalogLoading = false;
        if (data)  { this.catalogRows = data; this.catalogError = undefined; }
        if (error) { this.catalogError = this.reduceError(error); this.catalogRows = []; }
    }

    // ── Computed getters ────────────────────────────────────────────────────
    get isCatalog()  { return this.view === VIEW_CATALOG;  }
    get isCoverage() { return this.view === VIEW_COVERAGE; }
    get isSearch()   { return this.view === VIEW_SEARCH;   }

    get searchViewTitle() {
        return this.searchAgreementTypeLabel || 'Partner Agreement Search';
    }

    get hasCatalogRows()  { return this.catalogRows  && this.catalogRows.length  > 0; }
    get hasCoverageRows() { return this.coverageRows && this.coverageRows.length > 0; }

    get hasActionRequiredAccounts() {
        return (this.coverageMetrics?.needsAcceptance || 0) > 0;
    }

    get catalogColumns() { return CATALOG_COLUMNS; }

    get catalogResultSummary() {
        const n = this.catalogRows ? this.catalogRows.length : 0;
        return `Showing ${n} agreement type${n === 1 ? '' : 's'}`;
    }

    get sortedCatalogRows() {
        if (!this.catalogRows || this.catalogRows.length === 0) return [];
        const field = this.catalogSortField;
        const dir   = this.catalogSortDirection === 'asc' ? 1 : -1;
        return [...this.catalogRows].sort((a, b) => {
            const valA = a[field] ?? '';
            const valB = b[field] ?? '';
            if (typeof valA === 'number' && typeof valB === 'number') return (valA - valB) * dir;
            return String(valA).localeCompare(String(valB)) * dir;
        });
    }

    get coverageColumns() {
        return [
            {
                label: 'ACCOUNT NAME',
                type: 'button',
                fieldName: 'accountName',
                typeAttributes: { label: { fieldName: 'accountName' }, name: 'open_account', variant: 'base' },
                wrapText: true,
            },
            { label: 'MDM ID',          fieldName: 'mdmId',              type: 'text' },
            { label: 'SIGNED BY',       fieldName: 'signedByName',       type: 'text' },
            { label: 'AGREEMENT ID',    fieldName: 'agreementIdExternal', type: 'text' },
            { label: 'VERSION',         fieldName: 'version',            type: 'text' },
            { label: 'ACCEPTANCE DATE', fieldName: 'acceptanceDate',     type: 'date' },
            { label: 'PARTNER TYPE',    fieldName: 'partnerTypeName',    type: 'text', wrapText: true },
            {
                label: 'ACCOUNT STATUS',
                fieldName: 'accountStatusLabel',
                type: 'text',
                cellAttributes: { alignment: 'center', class: { fieldName: 'accountStatusBadgeClass' } },
            },
            { type: 'action', typeAttributes: { rowActions: [{ label: 'Open agreement', name: 'open_agreement' }] } },
        ];
    }

    get coverageResultSummary() {
        const start = this.coverageTotal === 0 ? 0 : (this.coveragePage - 1) * this.coveragePageSize + 1;
        const end   = Math.min(this.coveragePage * this.coveragePageSize, this.coverageTotal);
        return `Showing ${start}–${end} of ${this.coverageTotal} accounts`;
    }

    get coverageTotalPages() {
        return Math.max(1, Math.ceil(this.coverageTotal / this.coveragePageSize));
    }

    get coveragePageNumbers() {
        const total = this.coverageTotalPages;
        const cur   = this.coveragePage;
        const pages = [];
        let start = Math.max(1, cur - 2);
        let end   = Math.min(total, start + 4);
        start = Math.max(1, end - 4);
        for (let i = start; i <= end; i++) {
            pages.push({ label: String(i), value: i, variant: i === cur ? 'brand' : 'neutral' });
        }
        return pages;
    }

    get disableCovPrev() { return this.coveragePage <= 1 || this.coverageLoading; }
    get disableCovNext() { return this.coverageLoading || this.coveragePage >= this.coverageTotalPages; }

    get bulkSelectionLabel() {
        const n = this.coverageSelectedRows.length;
        return `${n} account${n === 1 ? '' : 's'} selected`;
    }

    get showBulkBar() { return this.isCoverage && this.coverageSelectedRows.length > 0; }

    get covTabAll()     { return `All (${this.coverageMetrics.totalAccounts || 0})`; }
    get covTabAccepted(){ return `Accepted (${this.coverageMetrics.accepted || 0})`; }
    get covTabNeeds()   { return `Needs Acceptance (${this.coverageMetrics.needsAcceptance || 0})`; }
    get covTabPending() { return `Pending (${this.coverageMetrics.pending || 0})`; }
    get covTabFailed()  { return `Failed (${this.coverageMetrics.failed || 0})`; }

    get coverageTabButtons() {
        const cur = this.coverageTab;
        const mk  = (v, label) => ({ value: v, label, variant: cur === v ? 'brand' : 'neutral' });
        return [
            mk('ALL',              this.covTabAll),
            mk('ACCEPTED',         this.covTabAccepted),
            mk('NEEDS_ACCEPTANCE', this.covTabNeeds),
            mk('PENDING',          this.covTabPending),
            mk('FAILED',           this.covTabFailed),
        ];
    }

    // ── Catalog handlers ────────────────────────────────────────────────────
    handleCatalogSort(event) {
        this.catalogSortField     = event.detail.fieldName;
        this.catalogSortDirection = event.detail.sortDirection;
    }

    handleCatalogRowAction(event) {
        const { action, row } = event.detail;
        if (!row) return;
        if (action.name === 'open_coverage') {
            this.openCoverage(row);
        }
    }

    // ── Navigation ──────────────────────────────────────────────────────────
    openCoverage(row) {
        this.searchAgreementTypeFilter = row.catalogKey || null;
        this.searchAgreementTypeLabel  = row.agreementName || null;
        this.view = VIEW_SEARCH;
        this.navigateTabWithState();
    }

    handleOpenAdvancedSearch() {
        this.searchAgreementTypeFilter = null;
        this.searchAgreementTypeLabel  = null;
        this.view = VIEW_SEARCH;
        this.navigateTabWithState();
    }

    handleBackToCatalog() {
        this.view = VIEW_CATALOG;
        this.coverageSelectedRows = [];
        this.searchAgreementTypeFilter = null;
        this.searchAgreementTypeLabel  = null;
        this.navigateTabWithState();
    }

    navigateTabWithState(extra) {
        const state = Object.assign({}, this.buildNavState(), extra || {});
        this[NavigationMixin.Navigate]({
            type: 'standard__navItemPage',
            attributes: { apiName: TAB_API },
            state,
        });
    }

    buildNavState() {
        const s = { c__view: this.view };
        if (this.view === VIEW_COVERAGE && this.coverageCatalogKey) {
            s.c__ckey     = encodeURIComponent(this.coverageCatalogKey);
            s.c__title    = this.coverageDisplayTitle || '';
            s.c__subtitle = this.coverageVersionLabel || '';
            s.c__tab      = this.coverageTab || 'ALL';
        } else if (this.view === VIEW_SEARCH && this.searchAgreementTypeFilter) {
            s.c__agreementType = encodeURIComponent(this.searchAgreementTypeFilter);
        }
        return s;
    }

    // ── Coverage handlers ───────────────────────────────────────────────────
    handleCoverageSearchChange(e) { this.coverageSearch = e.target.value; }

    handleCoverageSearchRun() {
        this.coveragePage = 1;
        this.loadCoverageAccounts();
    }

    handleCoverageTabClick(event) {
        const v = event.currentTarget.dataset.tab;
        if (v && v !== this.coverageTab) {
            this.coverageTab  = v;
            this.coveragePage = 1;
            this.navigateTabWithState();
            this.loadCoverageAccounts();
        }
    }

    handleViewActionRequired() {
        this.coverageTab  = 'NEEDS_ACCEPTANCE';
        this.coveragePage = 1;
        this.navigateTabWithState();
        this.loadCoverageAccounts();
    }

    handleCoverageRowSelection(event) {
        this.coverageSelectedRows = event.detail.selectedRows || [];
    }

    handleCoverageRowAction(event) {
        const { action, row } = event.detail;
        if (!row) return;
        if (action.name === 'open_account' && row.accountId) {
            this[NavigationMixin.Navigate]({
                type: 'standard__recordPage',
                attributes: { recordId: row.accountId, objectApiName: 'Account', actionName: 'view' },
            });
        } else if (action.name === 'open_agreement' && row.agreementId) {
            this[NavigationMixin.Navigate]({
                type: 'standard__recordPage',
                attributes: { recordId: row.agreementId, objectApiName: 'Partner_Agreement__c', actionName: 'view' },
            });
        }
    }

    handleBulkSendSignature() {
        this.dispatchEvent(new ShowToastEvent({
            title:   'Send for signature',
            message: 'Connect DocuSign or your e-signature flow to enable this action.',
            variant: 'info',
        }));
    }

    handleSelectAllAccounts() {
        this.dispatchEvent(new ShowToastEvent({
            title:   'Selection',
            message: 'Use row checkboxes to select accounts, or filter tabs to narrow the list.',
            variant: 'info',
        }));
    }

    handleClearCoverageSelection() {
        this.coverageSelectedRows = [];
        this.coverageTableKey += 1;
    }

    handleCovPrev() {
        if (this.coveragePage > 1) {
            this.coveragePage -= 1;
            this.navigateTabWithState();
            this.loadCoverageAccounts();
        }
    }

    handleCovNext() {
        if (this.coveragePage < this.coverageTotalPages) {
            this.coveragePage += 1;
            this.navigateTabWithState();
            this.loadCoverageAccounts();
        }
    }

    handleCovPageClick(event) {
        const p = parseInt(event.currentTarget.dataset.page, 10);
        if (!isNaN(p) && p !== this.coveragePage) {
            this.coveragePage = p;
            this.navigateTabWithState();
            this.loadCoverageAccounts();
        }
    }

    // ── Coverage data loading ───────────────────────────────────────────────
    async loadCoverageData() {
        if (!this.coverageCatalogKey) return;
        this.coverageLoading = true;
        this.coverageError   = undefined;
        try {
            this.coverageMetrics = await getCoverageMetrics({ catalogKey: this.coverageCatalogKey });
            await this.loadCoverageAccounts();
        } catch (e) {
            this.coverageError = this.reduceError(e);
        } finally {
            this.coverageLoading = false;
        }
    }

    async loadCoverageAccounts() {
        if (!this.coverageCatalogKey) return;
        this.coverageLoading = true;
        this.coverageError   = undefined;
        const req = {
            catalogKey:    this.coverageCatalogKey,
            acceptanceTab: this.coverageTab,
            searchText:    this.coverageSearch,
            pageSize:      this.coveragePageSize,
            pageNumber:    this.coveragePage,
        };
        try {
            const res          = await getCoverageAccounts({ req });
            this.coverageTotal = res.totalCount || 0;
            this.coverageRows  = res.rows       || [];
        } catch (e) {
            this.coverageRows  = [];
            this.coverageTotal = 0;
            this.coverageError = this.reduceError(e);
        } finally {
            this.coverageLoading = false;
        }
    }

    // ── Utilities ───────────────────────────────────────────────────────────
    reduceError(error) {
        if (Array.isArray(error.body))       return error.body.map(e => e.message).join(', ');
        if (error.body && error.body.message) return error.body.message;
        return error.message || String(error);
    }
}
