# Sales, customer quotations and tax controls

## Sales workspace

The sales workspace exposes active customers, quotations, confirmed sales orders, customer invoices and customer receipts. Receivables are sourced from the AR subledger balance view. Invoices are not created directly from this screen; the accepted-delivery invoicing workflow remains authoritative.

## Customer quotation workflow

Quotation drafts are priced only from:
- Active general or customer-specific price-list items; or
- Active customer pricing agreement lines.

The selected reference, product, unit, quantity, price and currency are revalidated by the database at draft creation. Manual selling prices and unapproved discounts are not accepted by this draft function. The price is stored on the quotation line as a snapshot.

Lifecycle:
1. Create draft from an active customer and approved price references.
2. Submit the draft for approval.
3. A different authorised user approves or rejects with a reason.
4. Only an approved, unexpired quotation can be marked sent; a communication reference is required.

The system does not send email or WhatsApp automatically. Marking a quotation as sent records evidence of the external communication.

## Tax calculation

Each quotation line requires an active Tanzania tax code. The code must have either:
- An active effective tax rate with a documented legal reference and approval reference; or
- A documented NONE/exemption code with a legal description.

Tax rates declare their basis as PERCENT or DECIMAL. EXCLUSIVE, INCLUSIVE and NONE methods are calculated distinctly. Tax code, rate ID, rate value, rate basis and calculation method are snapshotted on each quotation line.

No tax code or rate is pre-seeded. The system currently has no tax codes, tax rates, active price lists or customer pricing agreements. Therefore quotation creation is intentionally blocked until Finance configures legally supported pricing and tax references. No VAT registration status or tax rate is assumed.

## Release gates

- Finance/qualified tax adviser must confirm MAEL FOODS tax registration and applicable treatment, then configure and approve Tanzania tax codes/rates with references.
- Sales must create and approve valid price lists or customer pricing agreements.
- Customer organisations and customer roles must be verified and activated.
- Sales-order creation/conversion from accepted quotations remains a separate workflow to complete and test.
