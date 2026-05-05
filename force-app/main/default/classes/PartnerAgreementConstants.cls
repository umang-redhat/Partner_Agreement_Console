/**
 * Shared constants for the Partner Agreement feature.
 * Centralises picklist values, sort identifiers, and governor-limit caps so
 * they never need to be duplicated or hard-coded as string literals.
 */
public class PartnerAgreementConstants {

    // ── Activation_Status__c picklist values ──────────────────────────────

    public static final String STATUS_ACCEPTED          = 'Accepted';
    public static final String STATUS_NEEDS_ACCEPTANCE  = 'Needs Acceptance';
    public static final String STATUS_PENDING           = 'Pending';
    public static final String STATUS_FAILED            = 'Failed';
    public static final String STATUS_ARCHIVED          = 'Archived';

    /** All values accepted by search / filter inputs. */
    public static final Set<String> VALID_STATUSES = new Set<String>{
        STATUS_ACCEPTED, STATUS_NEEDS_ACCEPTANCE, STATUS_PENDING,
        STATUS_FAILED,   STATUS_ARCHIVED
    };

    // ── Coverage acceptance-tab → status mapping ──────────────────────────

    /** Maps the LWC tab identifier to its Activation_Status__c value. */
    public static final Map<String, String> TAB_TO_STATUS = new Map<String, String>{
        'ACCEPTED'         => STATUS_ACCEPTED,
        'NEEDS_ACCEPTANCE' => STATUS_NEEDS_ACCEPTANCE,
        'PENDING'          => STATUS_PENDING,
        'FAILED'           => STATUS_FAILED
    };

    // ── Pagination / bulk-action limits ───────────────────────────────────

    /** Default number of rows per page when none is specified. */
    public static final Integer DEFAULT_PAGE_SIZE = 10;

    /** Maximum rows per page accepted from the client. */
    public static final Integer MAX_PAGE_SIZE = 100;

    /** Maximum SOQL OFFSET allowed by the Salesforce platform. */
    public static final Integer MAX_OFFSET = 2000;

    /**
     * Maximum IDs returned by getAllAgreementIds in one synchronous transaction.
     * Bounded by the platform's 50,000-row SOQL result limit.
     */
    public static final Integer MAX_BULK_IDS = 50000;
}
