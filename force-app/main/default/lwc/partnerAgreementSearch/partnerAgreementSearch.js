import { LightningElement, track, wire, api } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { CurrentPageReference } from 'lightning/navigation';
import getAgreementTypeOptions  from '@salesforce/apex/PartnerAgreementController.getAgreementTypeOptions';
import searchAgreements         from '@salesforce/apex/PartnerAgreementController.searchAgreements';
import getAllAgreementIds        from '@salesforce/apex/PartnerAgreementController.getAllAgreementIds';

const PAGE_SIZE = 10;

export default class PartnerAgreementSearch extends LightningElement {
    // ── table + pagination state ───────────────────────────────────────────
    @track rows             = [];
    @track totalCount       = 0;
    @track pageNumber       = 1;
    @track isLoading        = false;
    @track isSelectingAll   = false;
    @track showConfirmModal = false;
    @track errorMessage;
    @track selectedIds            = [];
    @track _uniqueAccountCount    = 0;
    @track isSelectAllTruncated   = false;
    @track isPageCapped           = false;
    sortField     = 'activationDate';
    sortDirection = 'desc';
    requestToken  = 0;

    // applied query filters (null until first Search click)
    qAccountName        = null;
    qMdmId              = null;
    qAgreementTypeKey   = null;
    qAgreementTypeName  = null;
    qActFrom            = null;
    qActTo              = null;

    /** When true, this component is hosted inside partnerAgreementConsole. */
    @api embedded = false;
    /** Pre-selected agreement type key (Pdf_Id__c) injected by the parent console. */
    @api agreementTypeFilter = null;
    /** CMT label for legacy fallback when parent pre-filters by type. */
    @api agreementTypeLabel = null;

    @track typeOptions = [{ label: 'All Agreement Types', value: 'ALL' }];
    @track selectedAgreementType = 'ALL';
    @track selectedStatus         = 'ALL';

    qStatus = null;

    hasPageRefInitialized = false;

    get statusOptions() {
        return [
            { label: 'All Statuses',      value: 'ALL' },
            { label: 'Needs Acceptance',  value: 'Needs Acceptance' },
            { label: 'Accepted',          value: 'Accepted' },
            { label: 'Pending',           value: 'Pending' },
            { label: 'Failed',            value: 'Failed' },
        ];
    }

    columns = [
        { label: 'Agreement #',     fieldName: 'agreementNumber',  sortable: true },
        { label: 'Agreement Name',  fieldName: 'agreementName',    sortable: true, wrapText: true },
        { label: 'Account Name',    fieldName: 'accountName',      sortable: true, wrapText: true },
        { label: 'MDM ID',          fieldName: 'mdmId',            sortable: true },
        {
            label: 'Agreement',
            fieldName: 'agreementLink',
            type: 'url',
            sortable: true,
            typeAttributes: { label: { fieldName: 'agreementLink' }, target: '_blank' },
        },
        { label: 'Status',          fieldName: 'activationStatus', sortable: true },
        {
            label: 'Activation Date', fieldName: 'activationDate', sortable: true,
            type: 'date', typeAttributes: { year: 'numeric', month: 'short', day: '2-digit' },
        },
        {
            label: 'Expiration Date', fieldName: 'expirationDate', sortable: true,
            type: 'date', typeAttributes: { year: 'numeric', month: 'short', day: '2-digit' },
        },
    ];

    // ──────────────────────────────────────────────────────────────────────
    connectedCallback() {
        this.loadTypeOptions();
    }

    @wire(CurrentPageReference)
    setPageRef(pageRef) {
        // ── Embedded mode: filter injected via @api prop, not URL ────────
        if (this.embedded) {
            if (!this.hasPageRefInitialized) {
                this.hasPageRefInitialized = true;
                // Apply the parent-injected filter right before searching
                if (this.agreementTypeFilter) {
                    this.qAgreementTypeKey        = this.agreementTypeFilter;
                    this.selectedAgreementType    = this.agreementTypeFilter;
                    this.qAgreementTypeName       = this.agreementTypeLabel || this.resolveTypeLabel(this.agreementTypeFilter);
                }
                this.executeSearch();
            }
            return;
        }

        // ── Standalone mode: read URL state params ───────────────────────
        const s = (pageRef && pageRef.state) ? pageRef.state : {};
        const rawType   = s.c__agreementType;
        const rawStatus = s.c__status;

        if (rawType || rawStatus) {
            let decodedType = rawType || '';
            let decodedStatus = rawStatus || '';
            try { decodedType   = rawType   ? decodeURIComponent(rawType)   : ''; } catch (e) { /* keep raw */ }
            try { decodedStatus = rawStatus ? decodeURIComponent(rawStatus) : ''; } catch (e) { /* keep raw */ }

            this.selectedAgreementType = decodedType   || 'ALL';
            this.selectedStatus        = decodedStatus || 'ALL';
            this.qAgreementTypeKey     = decodedType   || null;
            this.qAgreementTypeName    = decodedType ? this.resolveTypeLabel(decodedType) : null;
            this.qAccountName          = null;
            this.qMdmId                = null;
            this.qActFrom              = null;
            this.qActTo                = null;
            this.qStatus               = decodedStatus || null;
            this.pageNumber            = 1;
            this.selectedIds           = [];
        } else if (!this.hasPageRefInitialized) {
            this.selectedAgreementType = 'ALL';
            this.selectedStatus        = 'ALL';
            this.qAgreementTypeKey     = null;
            this.qAgreementTypeName    = null;
            this.qStatus               = null;
        }

        this.hasPageRefInitialized = true;
        this.executeSearch();
    }

    // ── computed getters ───────────────────────────────────────────────────
    get totalPages() {
        return Math.max(1, Math.ceil(this.totalCount / PAGE_SIZE));
    }
    get rowNumberOffset() {
        return (this.pageNumber - 1) * PAGE_SIZE;
    }
    get disablePrev() {
        return this.isLoading || this.pageNumber <= 1;
    }
    get disableNext() {
        return this.isLoading || this.pageNumber >= this.totalPages;
    }
    get disableReacceptance() {
        return this.selectedIds.length === 0;
    }
    get disableSelectAll() {
        return this.isLoading || this.isSelectingAll || this.totalCount === 0;
    }
    get selectAllLabel() {
        return this.isSelectingAll
            ? 'Selecting…'
            : `Select All ${this.totalCount} Results`;
    }
    get selectedSummary() {
        return this.selectedIds.length > 0
            ? `${this.selectedIds.length} record(s) selected`
            : '';
    }
    get resultSummary() {
        if (this.totalCount === 0) return 'No records found';
        const start = (this.pageNumber - 1) * PAGE_SIZE + 1;
        const end   = Math.min(this.pageNumber * PAGE_SIZE, this.totalCount);
        return `Showing ${start}–${end} of ${this.totalCount}`;
    }
    get showEmptyState() {
        return !this.isLoading && this.rows.length === 0;
    }
    get uniqueAccountCount() {
        return this._uniqueAccountCount;
    }

    // ── type options ───────────────────────────────────────────────────────
    async loadTypeOptions() {
        try {
            const opts = await getAgreementTypeOptions();
            this.typeOptions = [
                { label: 'All Agreement Types', value: 'ALL' },
                ...(opts || []).map(o => ({ label: o.label, value: o.value })),
            ];
            if (this.qAgreementTypeKey && !this.qAgreementTypeName) {
                this.qAgreementTypeName = this.resolveTypeLabel(this.qAgreementTypeKey);
            }
        } catch (e) {
            this.typeOptions = [{ label: 'All Agreement Types', value: 'ALL' }];
        }
    }

    resolveTypeLabel(typeKey) {
        if (!typeKey || typeKey === 'ALL') return null;
        const match = (this.typeOptions || []).find(o => o.value === typeKey);
        return match ? match.label : null;
    }

    applyTypeSelection(typeKey) {
        if (!typeKey || typeKey === 'ALL') {
            this.qAgreementTypeKey   = null;
            this.qAgreementTypeName  = null;
            return;
        }
        this.qAgreementTypeKey  = typeKey;
        this.qAgreementTypeName = this.resolveTypeLabel(typeKey);
    }

    // ── read current filter values directly from DOM ───────────────────────
    readFiltersFromDom() {
        const get = (dataId) => {
            const el = this.template.querySelector(`[data-id="${dataId}"]`);
            return el ? (el.value || '') : '';
        };
        return {
            accountName:   get('accountName').trim(),
            mdmId:         get('mdmId').trim(),
            agreementType: get('agreementType'),
            status:        get('status'),
            actFrom:       get('actFrom'),
            actTo:         get('actTo'),
        };
    }

    // ── build the current-filter JSON payload ──────────────────────────────
    buildFilterJson() {
        return JSON.stringify({
            accountName:        this.qAccountName,
            mdmId:              this.qMdmId,
            agreementTypeKey:   this.qAgreementTypeKey,
            agreementTypeName:  this.qAgreementTypeName,
            activationStatus:   this.qStatus,
            activationDateFrom: this.qActFrom,
            activationDateTo:   this.qActTo,
        });
    }

    // ── search ─────────────────────────────────────────────────────────────
    handleSearch() {
        const f = this.readFiltersFromDom();

        if (f.actFrom && f.actTo && f.actFrom > f.actTo) {
            this.errorMessage = 'Activation Date From cannot be after To.';
            return;
        }

        this.qAccountName          = f.accountName   || null;
        this.qMdmId                = f.mdmId         || null;
        this.applyTypeSelection((f.agreementType && f.agreementType !== 'ALL') ? f.agreementType : null);
        this.qStatus               = (f.status && f.status !== 'ALL') ? f.status : null;
        this.selectedAgreementType = f.agreementType || 'ALL';
        this.selectedStatus        = f.status        || 'ALL';
        this.qActFrom              = f.actFrom       || null;
        this.qActTo                = f.actTo         || null;
        this.pageNumber            = 1;
        this.selectedIds           = [];
        this._uniqueAccountCount   = 0;
        this.isSelectAllTruncated  = false;
        this.isPageCapped          = false;
        this.executeSearch();
    }

    handleClear() {
        ['accountName', 'mdmId', 'actFrom', 'actTo'].forEach(id => {
            const el = this.template.querySelector(`[data-id="${id}"]`);
            if (el) el.value = '';
        });
        this.qAccountName          = null;
        this.qMdmId                = null;
        this.qAgreementTypeKey     = null;
        this.qAgreementTypeName    = null;
        this.qStatus               = null;
        this.selectedAgreementType = 'ALL';
        this.selectedStatus        = 'ALL';
        this.qActFrom              = null;
        this.qActTo                = null;
        this.pageNumber            = 1;
        this.rows                  = [];
        this.totalCount            = 0;
        this.selectedIds           = [];
        this._uniqueAccountCount   = 0;
        this.isSelectAllTruncated  = false;
        this.isPageCapped          = false;
        this.errorMessage          = null;
        this.executeSearch();
    }

    handleEnter(event) {
        if (event.key === 'Enter') this.handleSearch();
    }

    // ── sort ───────────────────────────────────────────────────────────────
    handleSort(event) {
        this.sortField     = event.detail.fieldName;
        this.sortDirection = event.detail.sortDirection;
        this.pageNumber    = 1;
        this.executeSearch();
    }

    // ── pagination ─────────────────────────────────────────────────────────
    handlePrev() {
        if (this.disablePrev) return;
        this.pageNumber -= 1;
        this.executeSearch();
    }
    handleNext() {
        if (this.disableNext) return;
        this.pageNumber += 1;
        this.executeSearch();
    }

    // ── row selection ──────────────────────────────────────────────────────
    handleRowSelection(event) {
        const selectedRows = event.detail.selectedRows || [];
        const pageIds      = new Set(selectedRows.map(r => r.agreementId));
        const currentIds   = new Set(this.rows.map(r => r.agreementId));

        // Preserve selections from other pages; replace only current-page selections
        const otherPageIds   = this.selectedIds.filter(id => !currentIds.has(id));
        this.selectedIds     = [...otherPageIds, ...pageIds];

        // Recompute unique accounts from all currently visible rows that are selected
        const allSelectedSet = new Set(this.selectedIds);
        const accountIds     = new Set(
            this.rows
                .filter(r => allSelectedSet.has(r.agreementId) && r.accountName)
                .map(r => r.accountName)
        );
        this._uniqueAccountCount = accountIds.size;
    }

    // ── select all results (across all pages) ──────────────────────────────
    async handleSelectAll() {
        if (this.disableSelectAll) return;
        this.isSelectingAll         = true;
        this.isSelectAllTruncated   = false;
        this.errorMessage           = null;
        try {
            const result              = await getAllAgreementIds({ reqJson: this.buildFilterJson() });
            this.selectedIds          = result.ids               || [];
            this._uniqueAccountCount  = result.uniqueAccountCount || 0;
            this.isSelectAllTruncated = !!result.isTruncated;
        } catch (e) {
            this.errorMessage = this.extractError(e);
        } finally {
            this.isSelectingAll = false;
        }
    }

    // ── re-acceptance ──────────────────────────────────────────────────────
    handleSendReacceptance() {
        if (this.disableReacceptance) return;
        this.showConfirmModal = true;
    }

    handleCancelSend() {
        this.showConfirmModal = false;
    }

    handleConfirmSend() {
        this.showConfirmModal = false;
        this.dispatchEvent(new ShowToastEvent({
            title:   'Re-acceptance Submitted',
            message: `Re-acceptance request submitted for ${this.selectedIds.length} agreement(s).`,
            variant: 'success',
        }));
        this.selectedIds = [];
    }

    // ── core query ─────────────────────────────────────────────────────────
    async executeSearch() {
        const token       = ++this.requestToken;
        this.isLoading    = true;
        this.errorMessage = null;

        const reqJson = JSON.stringify({
            accountName:        this.qAccountName,
            mdmId:              this.qMdmId,
            agreementTypeKey:   this.qAgreementTypeKey,
            agreementTypeName:  this.qAgreementTypeName,
            activationStatus:   this.qStatus,
            activationDateFrom: this.qActFrom,
            activationDateTo:   this.qActTo,
            pageSize:           PAGE_SIZE,
            pageNumber:         this.pageNumber,
            sortField:          this.sortField,
            sortDirection:      this.sortDirection,
        });

        try {
            const result      = await searchAgreements({ reqJson });
            if (token !== this.requestToken) return;
            this.rows         = result.rows       || [];
            this.totalCount   = result.totalCount || 0;
            this.isPageCapped = !!result.isPageCapped;
        } catch (e) {
            if (token !== this.requestToken) return;
            this.rows         = [];
            this.totalCount   = 0;
            this.errorMessage = this.extractError(e);
        } finally {
            if (token === this.requestToken) this.isLoading = false;
        }
    }

    extractError(e) {
        if (Array.isArray(e?.body))  return e.body.map(x => x.message).join(', ');
        if (e?.body?.message)        return e.body.message;
        return e?.message || 'Unexpected error';
    }
}
