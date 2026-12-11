-- =====================================================================
-- MCCMS Demo Seed Data (PostgreSQL 14+)
-- Run AFTER mccms_ddl.sql has been executed on the 'mccms' database.
-- Includes 5 customers and 13 total shipments (R-13474 + 12 additional).
-- =====================================================================
BEGIN;

-- Session audit context required by trg_shipment_status()
SELECT set_config('mccms.employee_id', '1', true);

-- Login passwords (for databases created before this column was added)
ALTER TABLE employee ADD COLUMN IF NOT EXISTS password_hash varchar(255);
ALTER TABLE contact ADD COLUMN IF NOT EXISTS portal_password_hash varchar(255);

-- =====================================================================
-- 1. BRANCHES & EMPLOYEES
-- =====================================================================
INSERT INTO branch (company_id, branch_name, is_head_office, address, city, country, phone, email)
VALUES
  (1, 'Karachi Head Office', true,  'Plot 14-C, Block 6, PECHS, Shahrah-e-Faisal', 'Karachi', 'Pakistan', '+92-21-34550101', 'khi.ho@maalbardaar.pk'),
  (1, 'Port Qasim Operations', false, 'Gate 2, Customs Clearing Complex, Bin Qasim',   'Karachi', 'Pakistan', '+92-21-34720202', 'pq.ops@maalbardaar.pk')
ON CONFLICT (company_id, branch_name) DO NOTHING;

INSERT INTO employee (full_name, team, phone, email, hire_date, branch_id, is_active)
VALUES
  ('Bilal Ahmed',   'CSM',        '+92-300-2100001', 'bilal.ahmed@maalbardaar.pk',   '2023-03-01', 1, true),
  ('Hina Siddiqui', 'CSM',        '+92-300-2100005', 'hina.siddiqui@maalbardaar.pk', '2023-09-01', 1, true),
  ('Sana Tariq',    'Operations', '+92-300-2100002', 'sana.tariq@maalbardaar.pk',    '2023-06-15', 2, true),
  ('Kamran Raza',   'Field',      '+92-300-2100003', 'kamran.raza@maalbardaar.pk',   '2024-01-10', 2, true),
  ('Ayesha Siddiq', 'Management', '+92-300-2100004', 'ayesha.siddiq@maalbardaar.pk', '2022-08-01', 1, true),
  ('Faraz Qureshi', 'Accounts',   '+92-300-2100006', 'faraz.qureshi@maalbardaar.pk', '2024-04-01', 1, true)
ON CONFLICT (email) DO NOTHING;

-- Demo login password for every demo employee: Demo@1234
-- (a salted scrypt hash; change it with: python set_password.py <email>)
UPDATE employee SET password_hash = 'scrypt:32768:8:1$lKak6K2PIa8R4qo3$e0782e7a67276651f83613af42fdc8894ec9f2bf0a39583506204e398f0f50aab3738089d9ee15cdf963d643cf4932ee8d0fc5f566d21733c0136ddc6889e207'
 WHERE password_hash IS NULL AND email LIKE '%@maalbardaar.pk';

-- =====================================================================
-- 2. PARTIES, BANK ACCOUNTS, CUSTOMERS, SUPPLIERS, CONTACTS & ADDRESSES
-- =====================================================================
INSERT INTO party (party_name, party_kind, ntn, gst_no, country, is_active)
VALUES
  ('Indus Precision Textiles Ltd',  'Organisation', '2984712-1', '12-00-8471-012-45', 'Pakistan', true),
  ('Mehran Agro Foods (Pvt) Ltd',   'Organisation', '4192058-7', '17-00-1920-058-19', 'Pakistan', true),
  ('Ravi Pharma & Surgical Co.',    'Organisation', '5839201-4', '12-00-5839-201-60', 'Pakistan', true),
  ('Chenab Polymer & Packaging',    'Organisation', '6301948-2', '12-00-6301-948-22', 'Pakistan', true),
  ('Khyber Auto Components Ltd',    'Organisation', '7482910-6', '12-00-7482-910-71', 'Pakistan', true),
  ('Maersk Line Pakistan',          'Organisation', '7102938-4', '12-00-7102-938-11', 'Denmark',  true),
  ('Qasim International Terminal',  'Organisation', '5520194-3', '12-00-5520-194-80', 'Pakistan', true),
  ('Al-Fatah Customs Clearing',     'Organisation', '6631029-8', '12-00-6631-029-33', 'Pakistan', true),
  ('Pakistan Customs Collectorate',   'Organisation', '9000001-0', NULL,                'Pakistan', true),
  ('Emirates SkyCargo',             'Organisation', '8812045-1', NULL,                'UAE',      true),
  ('Shenzhen Bright Solar Co.',     'Organisation', NULL,        NULL,                'China',    true),
  ('Hamburg Specialty Chemicals',   'Organisation', NULL,        NULL,                'Germany',  true),
  ('Dubai MedTech Supplies',        'Organisation', NULL,        NULL,                'UAE',      true)
ON CONFLICT (ntn) DO NOTHING;

-- Bank accounts
INSERT INTO bank_account (owner_company_id, owner_party_id, bank_name, account_no, branch_name)
SELECT 1, NULL, 'Meezan Bank', '0104-0105892341', 'Shahrah-e-Faisal Branch'
WHERE NOT EXISTS (
  SELECT 1 FROM bank_account WHERE bank_name = 'Meezan Bank' AND account_no = '0104-0105892341'
);

INSERT INTO bank_account (owner_company_id, owner_party_id, bank_name, account_no, branch_name)
SELECT NULL, p.party_id, 'Habib Bank Limited', '2290-79011482-03', 'I.I. Chundrigar Branch'
FROM party p
WHERE p.party_name = 'Maersk Line Pakistan'
  AND NOT EXISTS (
    SELECT 1 FROM bank_account WHERE bank_name = 'Habib Bank Limited' AND account_no = '2290-79011482-03'
  );

INSERT INTO bank_account (owner_company_id, owner_party_id, bank_name, account_no, branch_name)
SELECT NULL, p.party_id, 'MCB Bank', '0841-0029384710', 'Clifton Branch'
FROM party p
WHERE p.party_name = 'Al-Fatah Customs Clearing'
  AND NOT EXISTS (
    SELECT 1 FROM bank_account WHERE bank_name = 'MCB Bank' AND account_no = '0841-0029384710'
  );

-- 5 Customers (all active with NTN per BR1)
INSERT INTO customer (party_id, status, status_changed_by, demand_format, account_manager_id)
SELECT p.party_id, 'Active', NULL, cfg.fmt, e.employee_id
FROM party p
JOIN (VALUES
  ('Indus Precision Textiles Ltd', 'Duty Demand'),
  ('Mehran Agro Foods (Pvt) Ltd',  'Duty Assessment Sheet'),
  ('Ravi Pharma & Surgical Co.',   'Demand Letter'),
  ('Chenab Polymer & Packaging',   'Duty Demand'),
  ('Khyber Auto Components Ltd',   'Duty Demand')
) AS cfg(cname, fmt) ON p.party_name = cfg.cname
CROSS JOIN LATERAL (
  SELECT employee_id FROM employee
  WHERE email = CASE WHEN cfg.cname IN ('Ravi Pharma & Surgical Co.', 'Khyber Auto Components Ltd')
                     THEN 'hina.siddiqui@maalbardaar.pk'
                     ELSE 'bilal.ahmed@maalbardaar.pk' END
) e
ON CONFLICT (party_id) DO NOTHING;

-- Suppliers
INSERT INTO supplier (party_id, supplier_type, tax_category, tax_withholding_category, default_bank_account_id, apply_tds)
SELECT p.party_id, 'Shipping Line', 'Corporate', 'WHT-SHIP-01', ba.bank_account_id, true
FROM party p
LEFT JOIN bank_account ba ON ba.owner_party_id = p.party_id
WHERE p.party_name = 'Maersk Line Pakistan'
ON CONFLICT (party_id) DO NOTHING;

INSERT INTO supplier (party_id, supplier_type, tax_category, tax_withholding_category, default_bank_account_id, apply_tds)
SELECT p.party_id, 'Port Terminal', 'Corporate', 'WHT-PORT-02', NULL, true
FROM party p
WHERE p.party_name = 'Qasim International Terminal'
ON CONFLICT (party_id) DO NOTHING;

INSERT INTO supplier (party_id, supplier_type, tax_category, tax_withholding_category, default_bank_account_id, apply_tds)
SELECT p.party_id, 'Clearing Agent', 'Corporate', 'WHT-AGT-03', ba.bank_account_id, true
FROM party p
LEFT JOIN bank_account ba ON ba.owner_party_id = p.party_id
WHERE p.party_name = 'Al-Fatah Customs Clearing'
ON CONFLICT (party_id) DO NOTHING;

INSERT INTO supplier (party_id, supplier_type, tax_category, tax_withholding_category, default_bank_account_id, apply_tds)
SELECT p.party_id, 'Customs Regulator', 'Government', 'EXEMPT', NULL, false
FROM party p
WHERE p.party_name = 'Pakistan Customs Collectorate'
ON CONFLICT (party_id) DO NOTHING;

INSERT INTO supplier (party_id, supplier_type, tax_category, tax_withholding_category, default_bank_account_id, apply_tds)
SELECT p.party_id, 'Airline', 'Corporate', 'WHT-AIR-04', NULL, false
FROM party p
WHERE p.party_name = 'Emirates SkyCargo'
ON CONFLICT (party_id) DO NOTHING;

-- Shipping line subtype
INSERT INTO shipping_line (party_id, supplier_type, carrier_code, owns_containers)
SELECT party_id, 'Shipping Line', 'MAEU', true
FROM party
WHERE party_name = 'Maersk Line Pakistan'
ON CONFLICT (party_id) DO NOTHING;

-- Contacts & addresses for all 5 customers
INSERT INTO contact (party_id, contact_name, phone, email, is_primary)
SELECT p.party_id, c.cname, c.phone, c.email, true
FROM party p
JOIN (VALUES
  ('Indus Precision Textiles Ltd', 'Tariq Mahmood', '+92-321-8890112', 't.mahmood@indusprecision.pk'),
  ('Mehran Agro Foods (Pvt) Ltd',  'Faisal Karim',  '+92-333-4410987', 'f.karim@mehranagro.pk'),
  ('Ravi Pharma & Surgical Co.',   'Dr. Nadia Azhar','+92-300-5511223', 'n.azhar@ravipharma.pk'),
  ('Chenab Polymer & Packaging',   'Usman Ghani',   '+92-322-7788990', 'u.ghani@chenabpolymer.pk'),
  ('Khyber Auto Components Ltd',   'Zeeshan Haider','+92-345-6611882', 'z.haider@khyberauto.pk')
) AS c(pname, cname, phone, email) ON p.party_name = c.pname
WHERE NOT EXISTS (SELECT 1 FROM contact ct WHERE ct.party_id = p.party_id AND ct.is_primary);

-- Client portal: each customer's primary contact logs in with its email and the password Demo@1234
UPDATE contact ct SET portal_password_hash = 'scrypt:32768:8:1$lKak6K2PIa8R4qo3$e0782e7a67276651f83613af42fdc8894ec9f2bf0a39583506204e398f0f50aab3738089d9ee15cdf963d643cf4932ee8d0fc5f566d21733c0136ddc6889e207'
 WHERE ct.is_primary AND ct.email IS NOT NULL AND ct.portal_password_hash IS NULL
   AND EXISTS (SELECT 1 FROM customer c WHERE c.party_id = ct.party_id);

INSERT INTO address (party_id, address_type, line_1, line_2, city, country, is_primary)
SELECT p.party_id, 'Billing', a.line_1, NULL, 'Karachi', 'Pakistan', true
FROM party p
JOIN (VALUES
  ('Indus Precision Textiles Ltd', 'Plot 22, Sector 7-A, Korangi Industrial Area'),
  ('Mehran Agro Foods (Pvt) Ltd',  'Plot 9, SITE Industrial Estate'),
  ('Ravi Pharma & Surgical Co.',   'Plot 118, Korangi Creek Industrial Park'),
  ('Chenab Polymer & Packaging',   'Plot 45, Landhi Industrial Trading Estate'),
  ('Khyber Auto Components Ltd',   'Plot 77, Bin Qasim Industrial Zone')
) AS a(pname, line_1) ON p.party_name = a.pname
WHERE NOT EXISTS (SELECT 1 FROM address ad WHERE ad.party_id = p.party_id AND ad.address_type = 'Billing' AND ad.is_primary);

-- =====================================================================
-- 3. REFERENCE & TARIFF DATA
-- =====================================================================
INSERT INTO exchange_rate (currency_code, rate_date, rate_to_pkr, rate_source)
VALUES
  ('USD', CURRENT_DATE - INTERVAL '1 day', 278.4500, 'NBP TT Selling'),
  ('USD', CURRENT_DATE,                 278.8000, 'NBP TT Selling')
ON CONFLICT (currency_code, rate_date) DO NOTHING;

INSERT INTO port (port_code, port_name, country, port_kind)
VALUES
  ('CNSHA', 'Shanghai Port',            'China',    'Sea'),
  ('DEHAM', 'Hamburg Port',             'Germany',  'Sea'),
  ('PKBQM', 'Port Muhammad Bin Qasim',  'Pakistan', 'Sea'),
  ('PKKHI', 'Karachi Port',             'Pakistan', 'Sea'),
  ('AEDXB', 'Dubai International',      'UAE',      'Air'),
  ('PKKHI', 'Jinnah International',     'Pakistan', 'Air')
ON CONFLICT (port_code) DO NOTHING;

INSERT INTO incoterm (incoterm_code, description)
VALUES
  ('CIF', 'Cost, Insurance and Freight'),
  ('FOB', 'Free on Board'),
  ('CFR', 'Cost and Freight')
ON CONFLICT (incoterm_code) DO NOTHING;

INSERT INTO hs_code (hs_code, description)
VALUES
  ('8448.4900', 'Parts and accessories of weaving machines or of their auxiliary machinery'),
  ('1905.3100', 'Sweet biscuits, waffles and wafers'),
  ('3004.9099', 'Other medicaments put up in measured doses or retail packings'),
  ('3901.2000', 'Polyethylene having a specific gravity of 0.94 or more'),
  ('8708.9900', 'Other parts and accessories of motor vehicles')
ON CONFLICT (hs_code) DO NOTHING;

INSERT INTO hs_tariff (hs_code, effective_from, cd_rate, acd_rate, st_rate, it_rate, excise_rate, sro_reference)
VALUES
  ('8448.4900', '2026-07-01',  5.00, 2.00, 18.00, 5.50, 0.00, 'SRO 321(I)/2026'),
  ('1905.3100', '2026-07-01', 20.00, 7.00, 18.00, 6.00, 0.00, 'Fifth Schedule PCT'),
  ('3004.9099', '2026-07-01',  0.00, 0.00,  0.00, 4.00, 0.00, 'Sixth Schedule PCT'),
  ('3901.2000', '2026-07-01',  3.00, 2.00, 18.00, 5.50, 0.00, 'SRO 321(I)/2026'),
  ('8708.9900', '2026-07-01', 20.00, 7.00, 18.00, 6.00, 0.00, 'Auto Policy SRO')
ON CONFLICT (hs_code, effective_from) DO NOTHING;

INSERT INTO tax_code (tax_code, description)
VALUES
  ('SRB-15', 'Sindh Revenue Board Services Tax 15%'),
  ('GST-18', 'Standard Sales Tax 18%'),
  ('EXEMPT', 'Zero-Rated / Exempt')
ON CONFLICT (tax_code) DO NOTHING;

INSERT INTO tax_rate (tax_code, rate_percent, effective_from)
VALUES
  ('SRB-15', 15.00, '2026-07-01'),
  ('GST-18', 18.00, '2026-07-01'),
  ('EXEMPT',  0.00, '2026-07-01')
ON CONFLICT (tax_code, effective_from) DO NOTHING;

INSERT INTO item (item_name, item_group, default_uom, default_tax_code, default_supplier_id, is_billable)
SELECT 'Customs Clearance & Agency Fee', 'Agency Commission', 'Job', 'SRB-15', NULL, true
WHERE NOT EXISTS (SELECT 1 FROM item WHERE item_name = 'Customs Clearance & Agency Fee');

INSERT INTO item (item_name, item_group, default_uom, default_tax_code, default_supplier_id, is_billable)
SELECT 'Customs Duty & Taxes', 'Duty & Tax', 'Job', 'EXEMPT', p.party_id, true
FROM party p WHERE p.party_name = 'Pakistan Customs Collectorate'
AND NOT EXISTS (SELECT 1 FROM item WHERE item_name = 'Customs Duty & Taxes');

INSERT INTO item (item_name, item_group, default_uom, default_tax_code, default_supplier_id, is_billable)
SELECT 'Delivery Order & Demurrage', 'Shipping Line', 'Cntr', 'GST-18', p.party_id, true
FROM party p WHERE p.party_name = 'Maersk Line Pakistan'
AND NOT EXISTS (SELECT 1 FROM item WHERE item_name = 'Delivery Order & Demurrage');

INSERT INTO item (item_name, item_group, default_uom, default_tax_code, default_supplier_id, is_billable)
SELECT 'Terminal Wharfage & Handling', 'Port', 'Cntr', 'GST-18', p.party_id, true
FROM party p WHERE p.party_name = 'Qasim International Terminal'
AND NOT EXISTS (SELECT 1 FROM item WHERE item_name = 'Terminal Wharfage & Handling');

INSERT INTO number_series (series_code, doc_family, doc_type, next_number)
VALUES
  ('QTN-2026',  'SALES',    'QUOTATION',              1),
  ('SINV-2026', 'SALES',    'SALES_INVOICE',          1),
  ('PDO-2026',  'PURCHASE', 'PURCHASE_DELIVERY_ORDER', 1),
  ('PINV-2026', 'PURCHASE', 'PURCHASE_INVOICE',       1),
  ('EXP-2026',  'EXPENSE',  'EXPENSE_CLAIM',          1)
ON CONFLICT (series_code, doc_type) DO NOTHING;

-- =====================================================================
-- 4. CONTRACTS FOR ALL 5 CUSTOMERS
-- =====================================================================
INSERT INTO contract (customer_id, start_date, end_date, billing_basis, agency_fee, margin_percent, payment_terms_days, status)
SELECT p.party_id, CURRENT_DATE - INTERVAL '60 days', CURRENT_DATE + INTERVAL '300 days',
       cfg.basis, cfg.fee, cfg.margin, cfg.terms, 'Active'
FROM party p
JOIN (VALUES
  ('Indus Precision Textiles Ltd', 'Per Container', 35000.00, 12.50, 30),
  ('Mehran Agro Foods (Pvt) Ltd',  'Per Shipment',  28000.00, 10.00, 15),
  ('Ravi Pharma & Surgical Co.',   'Per Shipment',  32000.00, 11.00, 21),
  ('Chenab Polymer & Packaging',   'Per Container', 36000.00, 13.00, 30),
  ('Khyber Auto Components Ltd',   'Per Container', 34000.00, 12.00, 30)
) AS cfg(cname, basis, fee, margin, terms) ON p.party_name = cfg.cname
WHERE NOT EXISTS (
  SELECT 1 FROM contract c WHERE c.customer_id = p.party_id AND c.status = 'Active'
);

-- =====================================================================
-- 5. SHIPMENT #1 (BASELINE): R-13474 (FCL Ocean Import -> Gate Out + Invoice)
-- =====================================================================
INSERT INTO shipment (
  job_no, contract_id, csm_id, branch_id, customer_reference_no, shipment_order_no,
  direction, mode, incoterm_code, payment_mode, origin_port_id, dest_port_id,
  terminal_supplier_id, clearing_agent_id, eta, arrival_date,
  lc_no, igm_no, igm_date, igm_index_no, be_no, be_date, gd_number,
  total_packages, package_type, gross_weight_kg, net_weight_kg, volume_cbm, status
)
SELECT
  'R-13474',
  (SELECT contract_id FROM contract c JOIN party p ON p.party_id = c.customer_id WHERE p.party_name = 'Indus Precision Textiles Ltd' LIMIT 1),
  (SELECT employee_id FROM employee WHERE email = 'bilal.ahmed@maalbardaar.pk'),
  (SELECT branch_id FROM branch WHERE branch_name = 'Port Qasim Operations'),
  'REF-IPT-2026-089', 'SO-88412', 'Import', 'Ocean', 'CIF', 'Contract',
  (SELECT port_id FROM port WHERE port_code = 'CNSHA'),
  (SELECT port_id FROM port WHERE port_code = 'PKBQM' AND port_kind = 'Sea'),
  (SELECT party_id FROM party WHERE party_name = 'Qasim International Terminal'),
  (SELECT party_id FROM party WHERE party_name = 'Al-Fatah Customs Clearing'),
  CURRENT_DATE - INTERVAL '5 days', CURRENT_DATE - INTERVAL '4 days',
  'LC-MBL-994812', 'IGM-2026-4412', CURRENT_DATE - INTERVAL '4 days', 'IDX-18',
  'BE-778120', CURRENT_DATE - INTERVAL '3 days', 'KAPE-HC-90412',
  45, 'Wooden Crates', 14200.00, 12850.00, 26.400, 'Documents Received'
ON CONFLICT (job_no) DO NOTHING;

INSERT INTO ocean_shipment (shipment_id, mode, load_type, shipping_line_id, vessel_name, voyage_no)
SELECT shipment_id, 'Ocean', 'FCL',
       (SELECT party_id FROM party WHERE party_name = 'Maersk Line Pakistan'),
       'MAERSK JAKARTA', '624W'
FROM shipment WHERE job_no = 'R-13474'
ON CONFLICT (shipment_id) DO NOTHING;

INSERT INTO fcl_shipment (shipment_id, load_type, detention_free_days)
SELECT shipment_id, 'FCL', 14
FROM shipment WHERE job_no = 'R-13474'
ON CONFLICT (shipment_id) DO NOTHING;

INSERT INTO container (
  shipment_id, container_no, container_type_code, owner_party_id, seal_no,
  tare_weight_kg, cargo_weight_kg, cargo_volume_cbm, plate_max_gross_kg,
  gate_out_date, empty_return_date
)
SELECT
  s.shipment_id, 'MSKU1234567', '20GP',
  (SELECT party_id FROM party WHERE party_name = 'Maersk Line Pakistan'),
  'SL-884920', 2220, 14200.00, 26.40, 30480,
  CURRENT_DATE - INTERVAL '1 day', NULL
FROM shipment s WHERE s.job_no = 'R-13474'
ON CONFLICT (shipment_id, container_no) DO NOTHING;

INSERT INTO shipment_item (
  shipment_id, hs_code, description, qty, uom, unit_price, currency_code,
  packages_count, package_type, gross_weight_kg, net_weight_kg, volume_cbm
)
SELECT
  s.shipment_id, '8448.4900', 'Automated Loom Reed & Shuttle Assemblies',
  45.000, 'Unit', 1200.0000, 'USD', 45, 'Wooden Crates', 14200.00, 12850.00, 26.400
FROM shipment s
WHERE s.job_no = 'R-13474'
  AND NOT EXISTS (SELECT 1 FROM shipment_item si WHERE si.shipment_id = s.shipment_id);

INSERT INTO shipment_document (
  shipment_id, doc_type, doc_number, issue_date, file_url, received_on,
  review_status, discrepancy_note, reviewed_by, reviewed_on
)
SELECT
  s.shipment_id, d.doc_type, d.doc_number,
  CURRENT_DATE - INTERVAL '10 days', d.file_url, CURRENT_DATE - INTERVAL '8 days',
  'Verified', NULL,
  (SELECT employee_id FROM employee WHERE email = 'sana.tariq@maalbardaar.pk'),
  CURRENT_DATE - INTERVAL '7 days'
FROM shipment s
CROSS JOIN (VALUES
  ('Master BL',          'MAEU-BL-55901', 'https://docs.local/r13474-mbl.pdf'),
  ('Commercial Invoice', 'INV-SHZ-3019',  'https://docs.local/r13474-inv.pdf'),
  ('Packing List',       'PL-SHZ-3019',   'https://docs.local/r13474-pl.pdf')
) AS d(doc_type, doc_number, file_url)
WHERE s.job_no = 'R-13474'
ON CONFLICT (shipment_id, doc_type, doc_number) DO NOTHING;

INSERT INTO document_header (
  doc_type, doc_family, doc_no, series_code, doc_date, due_date,
  shipment_id, party_id, branch_id, currency_code, exchange_rate, status, remarks
)
SELECT
  'PURCHASE_DELIVERY_ORDER', 'PURCHASE', 'PDO-2026-0001', 'PDO-2026',
  CURRENT_DATE - INTERVAL '2 days', CURRENT_DATE + INTERVAL '5 days',
  s.shipment_id, (SELECT party_id FROM party WHERE party_name = 'Maersk Line Pakistan'),
  s.branch_id, 'PKR', 1.0000, 'Submitted', 'Shipping line DO issued'
FROM shipment s WHERE s.job_no = 'R-13474'
ON CONFLICT (doc_no) DO NOTHING;

INSERT INTO purchase_delivery_order (doc_id, doc_type, do_number, issued_on, received_on)
SELECT h.doc_id, 'PURCHASE_DELIVERY_ORDER', 'DO-MAEU-77410',
       CURRENT_DATE - INTERVAL '2 days', CURRENT_DATE - INTERVAL '1 day'
FROM document_header h WHERE h.doc_no = 'PDO-2026-0001'
ON CONFLICT (doc_id) DO NOTHING;

UPDATE shipment SET status = 'Under Review'  WHERE job_no = 'R-13474' AND status = 'Documents Received';
UPDATE shipment SET status = 'Demand Sent'   WHERE job_no = 'R-13474' AND status = 'Under Review';
UPDATE shipment SET status = 'Arrived at Port' WHERE job_no = 'R-13474' AND status = 'Demand Sent';
UPDATE shipment SET status = 'GD Filed'      WHERE job_no = 'R-13474' AND status = 'Arrived at Port';
UPDATE shipment SET status = 'Customs Cleared' WHERE job_no = 'R-13474' AND status = 'GD Filed';
UPDATE shipment SET status = 'DO Obtained'   WHERE job_no = 'R-13474' AND status = 'Customs Cleared';
UPDATE shipment SET status = 'Gate Out'      WHERE job_no = 'R-13474' AND status = 'DO Obtained';

INSERT INTO document_header (
  doc_type, doc_family, doc_no, series_code, doc_date, due_date,
  shipment_id, party_id, branch_id, currency_code, exchange_rate, payment_terms_days, status, remarks
)
SELECT
  'SALES_INVOICE', 'SALES', 'SINV-2026-0001', 'SINV-2026',
  CURRENT_DATE, CURRENT_DATE + INTERVAL '30 days',
  s.shipment_id, c.customer_id, s.branch_id, 'PKR', 1.0000, 30, 'Submitted',
  'Final clearance and agency invoice for R-13474'
FROM shipment s
JOIN contract c ON c.contract_id = s.contract_id
WHERE s.job_no = 'R-13474'
ON CONFLICT (doc_no) DO NOTHING;

INSERT INTO sales_invoice (doc_id, doc_type, quotation_doc_id)
SELECT h.doc_id, 'SALES_INVOICE', NULL
FROM document_header h WHERE h.doc_no = 'SINV-2026-0001'
ON CONFLICT (doc_id) DO NOTHING;

INSERT INTO doc_line (
  doc_id, line_no, item_id, shipment_item_id, container_no, payee_supplier_id,
  entered_by, description, qty, uom, rate, tax_rate_id, tax_amount, incurred_on
)
SELECT
  h.doc_id, 1,
  (SELECT item_id FROM item WHERE item_name = 'Customs Clearance & Agency Fee'),
  (SELECT shipment_item_id FROM shipment_item WHERE shipment_id = h.shipment_id LIMIT 1),
  'MSKU1234567', NULL,
  (SELECT employee_id FROM employee WHERE email = 'bilal.ahmed@maalbardaar.pk'),
  'Customs clearance agency fee for R-13474',
  1.000, 'Job', 35000.00,
  (SELECT tax_rate_id FROM tax_rate WHERE tax_code = 'SRB-15' LIMIT 1),
  5250.00, CURRENT_DATE
FROM document_header h WHERE h.doc_no = 'SINV-2026-0001'
ON CONFLICT (doc_id, line_no) DO NOTHING;

INSERT INTO doc_item_calc (
  doc_id, doc_type, shipment_item_id, cfr_usd, freight_usd, insured_usd, landing_usd,
  import_value_pkr, cd_pkr, acd_pkr, st_pkr, it_pkr, excise_pkr, total_duty_pkr
)
SELECT
  h.doc_id, 'SALES_INVOICE', si.shipment_item_id,
  54000.00, 2400.00, 564.00, 569.64,
  16040560.00, 802028.00, 320811.20, 3079787.52, 942382.90, 0.00, 5145009.62
FROM document_header h
JOIN shipment_item si ON si.shipment_id = h.shipment_id
WHERE h.doc_no = 'SINV-2026-0001'
ON CONFLICT (doc_id, shipment_item_id) DO NOTHING;

-- =====================================================================
-- 6. 12 ADDITIONAL SAMPLE SHIPMENTS (R-13475 .. R-13486)
-- =====================================================================
-- R-13475: LCL Ocean Import (Mehran Agro) -> Under Review
INSERT INTO shipment (
  job_no, contract_id, csm_id, branch_id, customer_reference_no, shipment_order_no,
  direction, mode, incoterm_code, payment_mode, origin_port_id, dest_port_id,
  terminal_supplier_id, clearing_agent_id, eta, arrival_date,
  total_packages, package_type, gross_weight_kg, net_weight_kg, volume_cbm, status
)
SELECT
  'R-13475',
  (SELECT contract_id FROM contract c JOIN party p ON p.party_id = c.customer_id WHERE p.party_name = 'Mehran Agro Foods (Pvt) Ltd' LIMIT 1),
  (SELECT employee_id FROM employee WHERE email = 'bilal.ahmed@maalbardaar.pk'),
  (SELECT branch_id FROM branch WHERE branch_name = 'Port Qasim Operations'),
  'REF-MAF-101', 'SO-88415', 'Import', 'Ocean', 'CFR', 'Contract',
  (SELECT port_id FROM port WHERE port_code = 'DEHAM'),
  (SELECT port_id FROM port WHERE port_code = 'PKKHI' AND port_kind = 'Sea'),
  (SELECT party_id FROM party WHERE party_name = 'Qasim International Terminal'),
  (SELECT party_id FROM party WHERE party_name = 'Al-Fatah Customs Clearing'),
  CURRENT_DATE + INTERVAL '3 days', NULL,
  80, 'Cartons', 3400.00, 3100.00, 9.500, 'Documents Received'
ON CONFLICT (job_no) DO NOTHING;

INSERT INTO ocean_shipment (shipment_id, mode, load_type, shipping_line_id, vessel_name, voyage_no)
SELECT shipment_id, 'Ocean', 'LCL',
       (SELECT party_id FROM party WHERE party_name = 'Maersk Line Pakistan'),
       'MAERSK HANOI', '619E'
FROM shipment WHERE job_no = 'R-13475'
ON CONFLICT (shipment_id) DO NOTHING;

INSERT INTO lcl_shipment (shipment_id, load_type, cfs_supplier_id, consol_container_no, hbl_no)
SELECT shipment_id, 'LCL',
       (SELECT party_id FROM party WHERE party_name = 'Qasim International Terminal'),
       'MSKU7654321', 'HBL-HAM-9081'
FROM shipment WHERE job_no = 'R-13475'
ON CONFLICT (shipment_id) DO NOTHING;

UPDATE shipment SET status = 'Under Review' WHERE job_no = 'R-13475' AND status = 'Documents Received';

-- R-13476: Air Import (Ravi Pharma) -> Documents Received
INSERT INTO shipment (
  job_no, contract_id, csm_id, branch_id, customer_reference_no, shipment_order_no,
  direction, mode, incoterm_code, payment_mode, origin_port_id, dest_port_id,
  terminal_supplier_id, clearing_agent_id, eta,
  total_packages, package_type, gross_weight_kg, net_weight_kg, volume_cbm, status
)
SELECT
  'R-13476',
  (SELECT contract_id FROM contract c JOIN party p ON p.party_id = c.customer_id WHERE p.party_name = 'Ravi Pharma & Surgical Co.' LIMIT 1),
  (SELECT employee_id FROM employee WHERE email = 'hina.siddiqui@maalbardaar.pk'),
  (SELECT branch_id FROM branch WHERE branch_name = 'Karachi Head Office'),
  'REF-RPS-204', 'SO-88420', 'Import', 'Air', 'CIF', 'Collection',
  (SELECT port_id FROM port WHERE port_code = 'AEDXB'),
  (SELECT port_id FROM port WHERE port_code = 'PKKHI' AND port_kind = 'Air'),
  NULL,
  (SELECT party_id FROM party WHERE party_name = 'Al-Fatah Customs Clearing'),
  CURRENT_DATE + INTERVAL '1 day',
  12, 'Insulated Boxes', 420.00, 360.00, 2.100, 'Documents Received'
ON CONFLICT (job_no) DO NOTHING;

INSERT INTO air_shipment (shipment_id, mode, airline_id, airline_type, flight_no)
SELECT shipment_id, 'Air',
       (SELECT party_id FROM party WHERE party_name = 'Emirates SkyCargo'),
       'Airline', 'EK602'
FROM shipment WHERE job_no = 'R-13476'
ON CONFLICT (shipment_id) DO NOTHING;

-- R-13477: FCL Ocean Import (Chenab Polymer) -> GD Filed (with verified docs & GD number)
INSERT INTO shipment (
  job_no, contract_id, csm_id, branch_id, customer_reference_no, shipment_order_no,
  direction, mode, incoterm_code, payment_mode, origin_port_id, dest_port_id,
  terminal_supplier_id, clearing_agent_id, eta, arrival_date,
  igm_no, igm_date, igm_index_no, be_no, be_date, gd_number,
  total_packages, package_type, gross_weight_kg, net_weight_kg, volume_cbm, status
)
SELECT
  'R-13477',
  (SELECT contract_id FROM contract c JOIN party p ON p.party_id = c.customer_id WHERE p.party_name = 'Chenab Polymer & Packaging' LIMIT 1),
  (SELECT employee_id FROM employee WHERE email = 'bilal.ahmed@maalbardaar.pk'),
  (SELECT branch_id FROM branch WHERE branch_name = 'Port Qasim Operations'),
  'REF-CPP-309', 'SO-88425', 'Import', 'Ocean', 'CIF', 'Contract',
  (SELECT port_id FROM port WHERE port_code = 'CNSHA'),
  (SELECT port_id FROM port WHERE port_code = 'PKBQM' AND port_kind = 'Sea'),
  (SELECT party_id FROM party WHERE party_name = 'Qasim International Terminal'),
  (SELECT party_id FROM party WHERE party_name = 'Al-Fatah Customs Clearing'),
  CURRENT_DATE - INTERVAL '3 days', CURRENT_DATE - INTERVAL '2 days',
  'IGM-2026-4490', CURRENT_DATE - INTERVAL '2 days', 'IDX-04',
  'BE-778901', CURRENT_DATE - INTERVAL '1 day', 'KAPE-HC-90550',
  60, 'Jumbo Bags', 19500.00, 19200.00, 31.000, 'Documents Received'
ON CONFLICT (job_no) DO NOTHING;

INSERT INTO ocean_shipment (shipment_id, mode, load_type, shipping_line_id, vessel_name, voyage_no)
SELECT shipment_id, 'Ocean', 'FCL',
       (SELECT party_id FROM party WHERE party_name = 'Maersk Line Pakistan'),
       'MAERSK SURABAYA', '631W'
FROM shipment WHERE job_no = 'R-13477'
ON CONFLICT (shipment_id) DO NOTHING;

INSERT INTO fcl_shipment (shipment_id, load_type, detention_free_days)
SELECT shipment_id, 'FCL', 14
FROM shipment WHERE job_no = 'R-13477'
ON CONFLICT (shipment_id) DO NOTHING;

INSERT INTO container (
  shipment_id, container_no, container_type_code, owner_party_id, seal_no,
  tare_weight_kg, cargo_weight_kg, cargo_volume_cbm, plate_max_gross_kg,
  gate_out_date, empty_return_date
)
SELECT
  s.shipment_id, 'MSKU2345678', '20GP',
  (SELECT party_id FROM party WHERE party_name = 'Maersk Line Pakistan'),
  'SL-885001', 2240, 19500.00, 31.00, 30480, NULL, NULL
FROM shipment s WHERE s.job_no = 'R-13477'
ON CONFLICT (shipment_id, container_no) DO NOTHING;

INSERT INTO shipment_document (
  shipment_id, doc_type, doc_number, issue_date, file_url, received_on,
  review_status, discrepancy_note, reviewed_by, reviewed_on
)
SELECT
  s.shipment_id, d.doc_type, d.doc_number,
  CURRENT_DATE - INTERVAL '9 days', d.file_url, CURRENT_DATE - INTERVAL '7 days',
  'Verified', NULL,
  (SELECT employee_id FROM employee WHERE email = 'sana.tariq@maalbardaar.pk'),
  CURRENT_DATE - INTERVAL '6 days'
FROM shipment s
CROSS JOIN (VALUES
  ('Master BL',          'MAEU-BL-56012', 'https://docs.local/r13477-mbl.pdf'),
  ('Commercial Invoice', 'INV-SHZ-4102',  'https://docs.local/r13477-inv.pdf'),
  ('Packing List',       'PL-SHZ-4102',   'https://docs.local/r13477-pl.pdf')
) AS d(doc_type, doc_number, file_url)
WHERE s.job_no = 'R-13477'
ON CONFLICT (shipment_id, doc_type, doc_number) DO NOTHING;

UPDATE shipment SET status = 'Under Review'    WHERE job_no = 'R-13477' AND status = 'Documents Received';
UPDATE shipment SET status = 'Demand Sent'     WHERE job_no = 'R-13477' AND status = 'Under Review';
UPDATE shipment SET status = 'Arrived at Port' WHERE job_no = 'R-13477' AND status = 'Demand Sent';
UPDATE shipment SET status = 'GD Filed'        WHERE job_no = 'R-13477' AND status = 'Arrived at Port';

-- R-13478 .. R-13486: Additional varied FCL, LCL, and Air shipments across customers
INSERT INTO shipment (
  job_no, contract_id, csm_id, branch_id, customer_reference_no, shipment_order_no,
  direction, mode, incoterm_code, payment_mode, origin_port_id, dest_port_id,
  terminal_supplier_id, clearing_agent_id, eta, arrival_date,
  total_packages, package_type, gross_weight_kg, net_weight_kg, volume_cbm, status
)
SELECT
  v.job_no,
  (SELECT contract_id FROM contract c JOIN party p ON p.party_id = c.customer_id WHERE p.party_name = v.cust_name LIMIT 1),
  (SELECT employee_id FROM employee WHERE email = v.csm_email),
  (SELECT branch_id FROM branch WHERE branch_name = v.branch_name),
  v.ref_no, v.so_no, 'Import', v.mode, v.incoterm, v.pay_mode,
  (SELECT port_id FROM port WHERE port_code = v.orig_code AND port_kind = v.orig_kind),
  (SELECT port_id FROM port WHERE port_code = v.dest_code AND port_kind = v.dest_kind),
  CASE WHEN v.mode = 'Ocean' THEN (SELECT party_id FROM party WHERE party_name = 'Qasim International Terminal') ELSE NULL END,
  (SELECT party_id FROM party WHERE party_name = 'Al-Fatah Customs Clearing'),
  CURRENT_DATE + (v.eta_offset || ' days')::interval,
  CASE WHEN v.eta_offset < 0 THEN CURRENT_DATE + ((v.eta_offset + 1) || ' days')::interval ELSE NULL END,
  v.pkgs, v.pkg_type, v.gw, v.nw, v.vol, 'Documents Received'
FROM (VALUES
  ('R-13478', 'Khyber Auto Components Ltd',   'hina.siddiqui@maalbardaar.pk', 'Port Qasim Operations', 'REF-KAC-401', 'SO-88430', 'Ocean', 'CIF', 'Contract',   'CNSHA', 'Sea', 'PKBQM', 'Sea',  2, 120, 'Steel Cartons',   16400.00, 15100.00, 28.800),
  ('R-13479', 'Indus Precision Textiles Ltd',  'bilal.ahmed@maalbardaar.pk',   'Port Qasim Operations', 'REF-IPT-402', 'SO-88431', 'Ocean', 'FOB', 'Contract',   'DEHAM', 'Sea', 'PKKHI', 'Sea',  5,  90, 'Machine Pallets', 11200.00, 10050.00, 22.500),
  ('R-13480', 'Mehran Agro Foods (Pvt) Ltd',   'bilal.ahmed@maalbardaar.pk',   'Port Qasim Operations', 'REF-MAF-403', 'SO-88432', 'Ocean', 'CIF', 'Collection', 'CNSHA', 'Sea', 'PKBQM', 'Sea', -1,  55, 'Food Cartons',     2850.00,  2600.00,  7.400),
  ('R-13481', 'Ravi Pharma & Surgical Co.',    'hina.siddiqui@maalbardaar.pk', 'Karachi Head Office',   'REF-RPS-404', 'SO-88433', 'Air',   'CIF', 'Contract',   'AEDXB', 'Air', 'PKKHI', 'Air',  0,  18, 'Cold-Chain Box',    540.00,   475.00,  2.800),
  ('R-13482', 'Chenab Polymer & Packaging',    'bilal.ahmed@maalbardaar.pk',   'Port Qasim Operations', 'REF-CPP-405', 'SO-88434', 'Ocean', 'CFR', 'Contract',   'DEHAM', 'Sea', 'PKKHI', 'Sea',  4,  70, 'Resin Drums',     17800.00, 16900.00, 29.100),
  ('R-13483', 'Khyber Auto Components Ltd',   'hina.siddiqui@maalbardaar.pk', 'Karachi Head Office',   'REF-KAC-406', 'SO-88435', 'Air',   'FOB', 'Contract',   'AEDXB', 'Air', 'PKKHI', 'Air',  2,  24, 'Sensor Crates',     690.00,   610.00,  3.200),
  ('R-13484', 'Indus Precision Textiles Ltd',  'bilal.ahmed@maalbardaar.pk',   'Port Qasim Operations', 'REF-IPT-407', 'SO-88436', 'Ocean', 'CIF', 'Contract',   'CNSHA', 'Sea', 'PKBQM', 'Sea',  6,  65, 'Spindle Boxes',    4100.00,  3750.00, 11.200),
  ('R-13485', 'Mehran Agro Foods (Pvt) Ltd',   'bilal.ahmed@maalbardaar.pk',   'Port Qasim Operations', 'REF-MAF-408', 'SO-88437', 'Ocean', 'CIF', 'Contract',   'DEHAM', 'Sea', 'PKBQM', 'Sea',  7, 110, 'Ingredient Sacks',15600.00, 15000.00, 25.900),
  ('R-13486', 'Ravi Pharma & Surgical Co.',    'hina.siddiqui@maalbardaar.pk', 'Port Qasim Operations', 'REF-RPS-409', 'SO-88438', 'Ocean', 'CIF', 'Collection', 'CNSHA', 'Sea', 'PKKHI', 'Sea', -2,  40, 'Surgical Packs',   2150.00,  1900.00,  6.100)
) AS v(job_no, cust_name, csm_email, branch_name, ref_no, so_no, mode, incoterm, pay_mode, orig_code, orig_kind, dest_code, dest_kind, eta_offset, pkgs, pkg_type, gw, nw, vol)
ON CONFLICT (job_no) DO NOTHING;

-- Mode specializations for R-13478 .. R-13486
INSERT INTO ocean_shipment (shipment_id, mode, load_type, shipping_line_id, vessel_name, voyage_no)
SELECT s.shipment_id, 'Ocean', v.load_type,
       (SELECT party_id FROM party WHERE party_name = 'Maersk Line Pakistan'),
       v.vessel, v.voyage
FROM shipment s
JOIN (VALUES
  ('R-13478', 'FCL', 'MAERSK TOKYO',   '610W'),
  ('R-13479', 'FCL', 'MAERSK BREMEN',  '612E'),
  ('R-13480', 'LCL', 'MAERSK SEOUL',   '614W'),
  ('R-13482', 'FCL', 'MAERSK HAMBURG', '616E'),
  ('R-13484', 'LCL', 'MAERSK BUSAN',   '618W'),
  ('R-13485', 'FCL', 'MAERSK ROTTERDAM','620E'),
  ('R-13486', 'LCL', 'MAERSK NINGBO',  '622W')
) AS v(job_no, load_type, vessel, voyage) ON s.job_no = v.job_no
ON CONFLICT (shipment_id) DO NOTHING;

INSERT INTO fcl_shipment (shipment_id, load_type, detention_free_days)
SELECT s.shipment_id, 'FCL', 14
FROM shipment s
WHERE s.job_no IN ('R-13478', 'R-13479', 'R-13482', 'R-13485')
ON CONFLICT (shipment_id) DO NOTHING;

INSERT INTO container (
  shipment_id, container_no, container_type_code, owner_party_id, seal_no,
  tare_weight_kg, cargo_weight_kg, cargo_volume_cbm, plate_max_gross_kg,
  gate_out_date, empty_return_date
)
SELECT
  s.shipment_id, v.cntr_no, v.cntr_type,
  (SELECT party_id FROM party WHERE party_name = 'Maersk Line Pakistan'),
  v.seal_no, v.tare, v.cargo_w, v.cargo_v, 30480, NULL, NULL
FROM shipment s
JOIN (VALUES
  ('R-13478', 'MSKU3456789', '20GP', 'SL-886001', 2210, 16400.00, 28.80),
  ('R-13479', 'MSKU4567890', '20GP', 'SL-886002', 2230, 11200.00, 22.50),
  ('R-13482', 'MSKU5678901', '20GP', 'SL-886003', 2200, 17800.00, 29.10),
  ('R-13485', 'MSKU6789012', '20GP', 'SL-886004', 2225, 15600.00, 25.90)
) AS v(job_no, cntr_no, cntr_type, seal_no, tare, cargo_w, cargo_v) ON s.job_no = v.job_no
ON CONFLICT (shipment_id, container_no) DO NOTHING;

INSERT INTO lcl_shipment (shipment_id, load_type, cfs_supplier_id, consol_container_no, hbl_no)
SELECT s.shipment_id, 'LCL',
       (SELECT party_id FROM party WHERE party_name = 'Qasim International Terminal'),
       v.consol_no, v.hbl_no
FROM shipment s
JOIN (VALUES
  ('R-13480', 'MSKU7771111', 'HBL-SHA-7711'),
  ('R-13484', 'MSKU7772222', 'HBL-SHA-7722'),
  ('R-13486', 'MSKU7773333', 'HBL-SHA-7733')
) AS v(job_no, consol_no, hbl_no) ON s.job_no = v.job_no
ON CONFLICT (shipment_id) DO NOTHING;

INSERT INTO air_shipment (shipment_id, mode, airline_id, airline_type, flight_no)
SELECT s.shipment_id, 'Air',
       (SELECT party_id FROM party WHERE party_name = 'Emirates SkyCargo'),
       'Airline', v.flight_no
FROM shipment s
JOIN (VALUES
  ('R-13481', 'EK604'),
  ('R-13483', 'EK606')
) AS v(job_no, flight_no) ON s.job_no = v.job_no
ON CONFLICT (shipment_id) DO NOTHING;

-- Advance a couple of extra shipments one step so status_log has varied entries
UPDATE shipment SET status = 'Under Review' WHERE job_no IN ('R-13478', 'R-13481') AND status = 'Documents Received';

-- =====================================================================
-- 7. ALIGN SERIAL SEQUENCES WITH INSERTED ROWS
-- =====================================================================
SELECT setval(pg_get_serial_sequence('branch', 'branch_id'), COALESCE((SELECT MAX(branch_id) FROM branch), 1));
SELECT setval(pg_get_serial_sequence('employee', 'employee_id'), COALESCE((SELECT MAX(employee_id) FROM employee), 1));
SELECT setval(pg_get_serial_sequence('party', 'party_id'), COALESCE((SELECT MAX(party_id) FROM party), 1));
SELECT setval(pg_get_serial_sequence('bank_account', 'bank_account_id'), COALESCE((SELECT MAX(bank_account_id) FROM bank_account), 1));
SELECT setval(pg_get_serial_sequence('port', 'port_id'), COALESCE((SELECT MAX(port_id) FROM port), 1));
SELECT setval(pg_get_serial_sequence('tax_rate', 'tax_rate_id'), COALESCE((SELECT MAX(tax_rate_id) FROM tax_rate), 1));
SELECT setval(pg_get_serial_sequence('item', 'item_id'), COALESCE((SELECT MAX(item_id) FROM item), 1));
SELECT setval(pg_get_serial_sequence('contract', 'contract_id'), COALESCE((SELECT MAX(contract_id) FROM contract), 1));
SELECT setval(pg_get_serial_sequence('shipment', 'shipment_id'), COALESCE((SELECT MAX(shipment_id) FROM shipment), 1));
SELECT setval(pg_get_serial_sequence('shipment_status_log', 'log_id'), COALESCE((SELECT MAX(log_id) FROM shipment_status_log), 1));
SELECT setval(pg_get_serial_sequence('shipment_item', 'shipment_item_id'), COALESCE((SELECT MAX(shipment_item_id) FROM shipment_item), 1));
SELECT setval(pg_get_serial_sequence('shipment_document', 'document_id'), COALESCE((SELECT MAX(document_id) FROM shipment_document), 1));
SELECT setval(pg_get_serial_sequence('document_header', 'doc_id'), COALESCE((SELECT MAX(doc_id) FROM document_header), 1));
SELECT setval(pg_get_serial_sequence('doc_line', 'line_id'), COALESCE((SELECT MAX(line_id) FROM doc_line), 1));
SELECT setval(pg_get_serial_sequence('doc_item_calc', 'calc_id'), COALESCE((SELECT MAX(calc_id) FROM doc_item_calc), 1));

COMMIT;