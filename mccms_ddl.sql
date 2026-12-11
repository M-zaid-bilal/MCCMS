-- =====================================================================
-- MCCMS database schema - Maalbardaar Logistics
-- PostgreSQL 14+.  51 tables in 7 groups.
-- =====================================================================
BEGIN;

-- =====================================================================
-- B. COMPANY AND STAFF  (created first: parties reference employees)
-- =====================================================================
CREATE TABLE company (
  company_id    serial PRIMARY KEY,
  company_name  varchar(150) NOT NULL UNIQUE,
  ntn           varchar(15)  NOT NULL UNIQUE
);

CREATE TABLE branch (
  branch_id      serial PRIMARY KEY,
  company_id     int NOT NULL REFERENCES company,
  branch_name    varchar(80)  NOT NULL,
  is_head_office boolean NOT NULL DEFAULT false,
  address        varchar(255) NOT NULL,
  city           varchar(80)  NOT NULL,
  country        varchar(60)  NOT NULL,
  phone          varchar(20),
  email          varchar(120),
  UNIQUE (company_id, branch_name)
);
-- one head office per company, declaratively
CREATE UNIQUE INDEX uq_branch_head_office ON branch (company_id) WHERE is_head_office;

CREATE TABLE employee (
  employee_id serial PRIMARY KEY,
  full_name   varchar(100) NOT NULL,
  team        varchar(12)  NOT NULL CHECK (team IN ('CSM','Operations','Field','Accounts','Management')),
  phone       varchar(20)  NOT NULL,
  email       varchar(120) NOT NULL UNIQUE,
  hire_date   date NOT NULL,
  branch_id   int NOT NULL REFERENCES branch,
  is_active   boolean NOT NULL DEFAULT true,
  password_hash varchar(255),          -- werkzeug salted hash; NULL = cannot log in yet
  UNIQUE (employee_id, team)            -- target for "must be a CSM" composite FK
);

-- =====================================================================
-- A. PARTIES
-- =====================================================================
CREATE TABLE party (
  party_id   serial PRIMARY KEY,
  party_name varchar(150) NOT NULL,
  party_kind varchar(12)  NOT NULL CHECK (party_kind IN ('Organisation','Individual')),
  ntn        varchar(15)  UNIQUE,
  gst_no     varchar(20),
  country    varchar(60)  NOT NULL,
  is_active  boolean NOT NULL DEFAULT true
);

CREATE TABLE bank_account (
  bank_account_id  serial PRIMARY KEY,
  owner_company_id int REFERENCES company,
  owner_party_id   int REFERENCES party,
  bank_name        varchar(80) NOT NULL,
  account_no       varchar(40) NOT NULL,
  branch_name      varchar(80),
  CHECK (num_nonnulls(owner_company_id, owner_party_id) = 1),   -- exclusive arc
  UNIQUE (bank_name, account_no),
  UNIQUE (bank_account_id, owner_party_id)  -- lets SUPPLIER prove it owns its default account
);

CREATE TABLE customer (
  party_id           int PRIMARY KEY REFERENCES party,
  status             varchar(12) NOT NULL DEFAULT 'Active' CHECK (status IN ('Active','Blacklisted')),
  status_changed_by  int REFERENCES employee,
  demand_format      varchar(25) NOT NULL DEFAULT 'Duty Demand'
                     CHECK (demand_format IN ('Duty Demand','Demand Letter','Duty Assessment Sheet')),
  account_manager_id int REFERENCES employee,
  CHECK (status = 'Active' OR status_changed_by IS NOT NULL)   -- blacklisting names who did it
);

CREATE TABLE supplier (
  party_id                 int PRIMARY KEY REFERENCES party,
  supplier_type            varchar(20) NOT NULL CHECK (supplier_type IN
                           ('Shipping Line','Airline','Clearing Agent','Port Terminal','Transporter',
                            'Customs Regulator','Bank','Individual','Other')),
  tax_category             varchar(40),
  tax_withholding_category varchar(40),
  default_bank_account_id  int,
  apply_tds                boolean NOT NULL DEFAULT false,
  UNIQUE (party_id, supplier_type),
  -- the default account must belong to this supplier
  FOREIGN KEY (default_bank_account_id, party_id)
    REFERENCES bank_account (bank_account_id, owner_party_id)
);

CREATE TABLE shipping_line (           -- e.g. FSC, MSC, Maersk
  party_id        int PRIMARY KEY,
  supplier_type   varchar(20) NOT NULL DEFAULT 'Shipping Line' CHECK (supplier_type = 'Shipping Line'),
  carrier_code    varchar(10) NOT NULL UNIQUE,
  owns_containers boolean NOT NULL DEFAULT true,
  -- parent supplier must be typed 'Shipping Line'
  FOREIGN KEY (party_id, supplier_type) REFERENCES supplier (party_id, supplier_type)
);

CREATE TABLE contact (
  contact_id   serial PRIMARY KEY,
  party_id     int NOT NULL REFERENCES party,
  contact_name varchar(100) NOT NULL,
  phone        varchar(20),
  email        varchar(120),
  is_primary   boolean NOT NULL DEFAULT false,
  portal_password_hash varchar(255),          -- client portal login (salted hash); NULL = no portal access
  CHECK (phone IS NOT NULL OR email IS NOT NULL)
);
CREATE UNIQUE INDEX uq_contact_primary ON contact (party_id) WHERE is_primary;

CREATE TABLE address (
  address_id   serial PRIMARY KEY,
  party_id     int NOT NULL REFERENCES party,
  address_type varchar(12) NOT NULL CHECK (address_type IN ('Billing','Shipping','Office')),
  line_1       varchar(150) NOT NULL,
  line_2       varchar(150),
  city         varchar(80) NOT NULL,
  country      varchar(60) NOT NULL,
  is_primary   boolean NOT NULL DEFAULT false
);
CREATE UNIQUE INDEX uq_address_primary ON address (party_id, address_type) WHERE is_primary;

-- =====================================================================
-- C. REFERENCE AND TARIFF
-- =====================================================================
CREATE TABLE currency (
  currency_code  char(3) PRIMARY KEY CHECK (currency_code ~ '^[A-Z]{3}$'),
  currency_name  varchar(40) NOT NULL,
  decimal_places smallint NOT NULL DEFAULT 2 CHECK (decimal_places BETWEEN 0 AND 4)
);

CREATE TABLE exchange_rate (
  currency_code char(3) REFERENCES currency,
  rate_date     date,
  rate_to_pkr   numeric(12,4) NOT NULL CHECK (rate_to_pkr > 0),
  rate_source   varchar(20) NOT NULL CHECK (rate_source IN ('NBP TT Selling','Manual')),
  PRIMARY KEY (currency_code, rate_date),
  CHECK (currency_code <> 'PKR')
);

CREATE TABLE port (
  port_id   serial PRIMARY KEY,
  port_code varchar(8) NOT NULL UNIQUE CHECK (port_code ~ '^[A-Z]{2}[A-Z0-9]{3}$'),  -- UN/LOCODE
  port_name varchar(100) NOT NULL,
  country   varchar(60) NOT NULL,
  port_kind varchar(8) NOT NULL CHECK (port_kind IN ('Sea','Air','Dry'))
);

CREATE TABLE incoterm (
  incoterm_code char(3) PRIMARY KEY,
  description   varchar(80) NOT NULL
);

CREATE TABLE hs_code (
  hs_code     varchar(12) PRIMARY KEY CHECK (hs_code ~ '^[0-9]{4}\.[0-9]{2,4}$'),
  description varchar(255) NOT NULL
);

CREATE TABLE hs_tariff (
  hs_code        varchar(12) REFERENCES hs_code,
  effective_from date,
  cd_rate        numeric(5,2) NOT NULL CHECK (cd_rate     BETWEEN 0 AND 100),
  acd_rate       numeric(5,2) NOT NULL CHECK (acd_rate    BETWEEN 0 AND 100),  -- all rates bounded
  st_rate        numeric(5,2) NOT NULL CHECK (st_rate     BETWEEN 0 AND 100),
  it_rate        numeric(5,2) NOT NULL CHECK (it_rate     BETWEEN 0 AND 100),
  excise_rate    numeric(5,2) NOT NULL DEFAULT 0 CHECK (excise_rate BETWEEN 0 AND 100),
  sro_reference  varchar(60),
  PRIMARY KEY (hs_code, effective_from)
);

-- TAX_CODE split out so ITEM.default_tax_code becomes a real FK
CREATE TABLE tax_code (
  tax_code    varchar(12) PRIMARY KEY,
  description varchar(80) NOT NULL
);

CREATE TABLE tax_rate (
  tax_rate_id    serial PRIMARY KEY,
  tax_code       varchar(12) NOT NULL REFERENCES tax_code,
  rate_percent   numeric(5,2) NOT NULL CHECK (rate_percent BETWEEN 0 AND 100),
  effective_from date NOT NULL,
  UNIQUE (tax_code, effective_from)
);

CREATE TABLE item (
  item_id             serial PRIMARY KEY,
  item_name           varchar(100) NOT NULL UNIQUE,
  item_group          varchar(25) NOT NULL CHECK (item_group IN
                      ('Services','Duty & Tax','Port','Shipping Line','Transport',
                       'Field Expense','Agency Commission')),
  default_uom         varchar(10) NOT NULL DEFAULT 'Unit',
  default_tax_code    varchar(12) REFERENCES tax_code,
  default_supplier_id int REFERENCES supplier,
  is_billable         boolean NOT NULL DEFAULT true,
  CHECK (item_group <> 'Agency Commission' OR default_supplier_id IS NULL)  -- BR14
);

CREATE TABLE number_series (
  series_code varchar(20) PRIMARY KEY,
  doc_family  varchar(10) NOT NULL CHECK (doc_family IN ('SALES','PURCHASE','EXPENSE','PROJECT')),
  doc_type    varchar(25) NOT NULL,
  next_number int NOT NULL DEFAULT 1 CHECK (next_number >= 1),
  UNIQUE (series_code, doc_type)        -- header series must match its doc_type
);

-- container reference data (ISO size-type with weight and volume limits)
CREATE TABLE container_type (
  container_type_code varchar(4)   PRIMARY KEY,       -- 20GP, 40GP, 40HC
  description         varchar(60)  NOT NULL,
  size_ft             smallint     NOT NULL CHECK (size_ft IN (20, 40)),
  is_high_cube        boolean      NOT NULL DEFAULT false,
  tare_min_kg         numeric(7,0) NOT NULL,
  tare_max_kg         numeric(7,0) NOT NULL,
  payload_std_kg      numeric(7,0) NOT NULL,          -- typical max cargo
  payload_max_kg      numeric(7,0) NOT NULL,          -- absolute upper limit (line / road dependent)
  gross_min_kg        numeric(7,0) NOT NULL,          -- lowest plate max gross in service
  gross_max_kg        numeric(7,0) NOT NULL,          -- highest plate max gross
  volume_cbm          numeric(5,1) NOT NULL CHECK (volume_cbm > 0),
  CHECK (tare_min_kg > 0 AND tare_max_kg >= tare_min_kg),
  CHECK (payload_std_kg > 0 AND payload_max_kg >= payload_std_kg),
  CHECK (gross_min_kg > tare_max_kg AND gross_max_kg >= gross_min_kg),
  CHECK (NOT is_high_cube OR size_ft = 40)
);

-- lifecycle as a lookup instead of a hard-coded CHECK list
CREATE TABLE shipment_status (
  direction    varchar(6)  NOT NULL CHECK (direction IN ('Import','Export')),
  status       varchar(30) NOT NULL,
  seq_no       smallint    NOT NULL CHECK (seq_no >= 1),
  owning_team  varchar(12) NOT NULL CHECK (owning_team IN ('CSM','Operations','Field','Accounts','Management')),
  PRIMARY KEY (direction, status),
  UNIQUE (direction, seq_no)
);

-- =====================================================================
-- D. CONTRACT AND SHIPMENT CORE
-- =====================================================================
CREATE TABLE contract (
  contract_id        serial PRIMARY KEY,
  customer_id        int NOT NULL REFERENCES customer,
  start_date         date NOT NULL,
  end_date           date NOT NULL,
  billing_basis      varchar(15) NOT NULL CHECK (billing_basis IN ('Per Container','Per Shipment')),
  agency_fee         numeric(12,2) NOT NULL CHECK (agency_fee >= 0),
  margin_percent     numeric(5,2) NOT NULL DEFAULT 0 CHECK (margin_percent BETWEEN 0 AND 100),
  payment_terms_days smallint NOT NULL DEFAULT 0 CHECK (payment_terms_days >= 0),
  status             varchar(12) NOT NULL DEFAULT 'Active' CHECK (status IN ('Active','Terminated')),
  CHECK (end_date > start_date)
);

CREATE TABLE shipment (                -- the ERP "Project", e.g. R-13474
  shipment_id           serial PRIMARY KEY,
  job_no                varchar(20) NOT NULL UNIQUE,
  contract_id           int NOT NULL REFERENCES contract,
  csm_id                int NOT NULL,
  csm_team              varchar(12) NOT NULL DEFAULT 'CSM' CHECK (csm_team = 'CSM'),
  branch_id             int NOT NULL REFERENCES branch,
  customer_reference_no varchar(30),
  shipment_order_no     varchar(30),
  direction             varchar(6) NOT NULL CHECK (direction IN ('Import','Export')),
  mode                  varchar(5) NOT NULL CHECK (mode IN ('Air','Ocean')),   -- discriminator
  incoterm_code         char(3) REFERENCES incoterm,
  payment_mode          varchar(10) CHECK (payment_mode IN ('Contract','Collection')),
  origin_port_id        int REFERENCES port,
  dest_port_id          int REFERENCES port,
  terminal_supplier_id  int REFERENCES supplier,
  clearing_agent_id     int,                                         -- customs clearing agent (a SUPPLIER)
  clearing_agent_type   varchar(20) NOT NULL DEFAULT 'Clearing Agent' CHECK (clearing_agent_type = 'Clearing Agent'),
  eta                   date,
  arrival_date          date,
  lc_no                 varchar(40),
  igm_no                varchar(30),
  igm_date              date,
  igm_index_no          varchar(30),
  be_no                 varchar(30),
  be_date               date,
  gd_number             varchar(30) UNIQUE,
  total_packages        int CHECK (total_packages > 0),
  package_type          varchar(30),
  gross_weight_kg       numeric(12,2) CHECK (gross_weight_kg > 0),
  net_weight_kg         numeric(12,2) CHECK (net_weight_kg > 0),
  volume_cbm            numeric(10,3) CHECK (volume_cbm > 0),        -- needed for LCL and air
  status                varchar(30) NOT NULL DEFAULT 'Documents Received',
  closed_on             date,
  is_archived           boolean NOT NULL DEFAULT false,
  UNIQUE (shipment_id, mode),
  FOREIGN KEY (csm_id, csm_team) REFERENCES employee (employee_id, team),     -- BR5
  FOREIGN KEY (direction, status) REFERENCES shipment_status (direction, status),
  FOREIGN KEY (clearing_agent_id, clearing_agent_type) REFERENCES supplier (party_id, supplier_type),  -- must be a clearing agent
  CHECK (net_weight_kg IS NULL OR gross_weight_kg IS NULL OR net_weight_kg <= gross_weight_kg),
  CHECK (origin_port_id IS NULL OR dest_port_id IS NULL OR origin_port_id <> dest_port_id),
  CHECK (closed_on IS NULL OR status = 'Closed'),
  CHECK (NOT is_archived OR closed_on IS NOT NULL),
  CHECK (gd_number IS NULL OR be_no IS NOT NULL OR direction = 'Export')
);

-- mode specialisation: SHIPMENT -> {AIR, OCEAN} disjoint & total
CREATE TABLE air_shipment (
  shipment_id   int PRIMARY KEY,
  mode          varchar(5)  NOT NULL DEFAULT 'Air' CHECK (mode = 'Air'),
  airline_id    int,
  airline_type  varchar(20) NOT NULL DEFAULT 'Airline' CHECK (airline_type = 'Airline'),
  flight_no     varchar(10),
  FOREIGN KEY (shipment_id, mode)          REFERENCES shipment (shipment_id, mode),
  FOREIGN KEY (airline_id, airline_type)   REFERENCES supplier (party_id, supplier_type)
);

CREATE TABLE ocean_shipment (
  shipment_id      int PRIMARY KEY,
  mode             varchar(5) NOT NULL DEFAULT 'Ocean' CHECK (mode = 'Ocean'),
  load_type        varchar(3) NOT NULL CHECK (load_type IN ('FCL','LCL')),  -- discriminator
  shipping_line_id int NOT NULL REFERENCES shipping_line,   -- e.g. FSC
  vessel_name      varchar(80),
  voyage_no        varchar(20),
  UNIQUE (shipment_id, load_type),
  FOREIGN KEY (shipment_id, mode) REFERENCES shipment (shipment_id, mode)
);

-- OCEAN -> {FCL, LCL} disjoint & total
CREATE TABLE fcl_shipment (            -- full container load: owns one or more boxes
  shipment_id         int PRIMARY KEY,
  load_type           varchar(3) NOT NULL DEFAULT 'FCL' CHECK (load_type = 'FCL'),
  detention_free_days smallint NOT NULL DEFAULT 0 CHECK (detention_free_days >= 0),
  FOREIGN KEY (shipment_id, load_type) REFERENCES ocean_shipment (shipment_id, load_type)
);

CREATE TABLE lcl_shipment (            -- less than container load: shares a consolidated box
  shipment_id         int PRIMARY KEY,
  load_type           varchar(3) NOT NULL DEFAULT 'LCL' CHECK (load_type = 'LCL'),
  cfs_supplier_id     int REFERENCES supplier,         -- container freight station
  consol_container_no varchar(11) CHECK (consol_container_no ~ '^[A-Z]{3}[UJZ][0-9]{7}$'),
  hbl_no              varchar(30),
  FOREIGN KEY (shipment_id, load_type) REFERENCES ocean_shipment (shipment_id, load_type)
);

CREATE TABLE container (               -- weak entity, identified by its FCL shipment
  shipment_id         int NOT NULL REFERENCES fcl_shipment,   -- only FCL can own boxes
  container_no        varchar(11) NOT NULL CHECK (container_no ~ '^[A-Z]{3}[UJZ][0-9]{7}$'),  -- ISO 6346
  container_type_code varchar(4)  NOT NULL REFERENCES container_type,
  owner_party_id      int NOT NULL REFERENCES shipping_line,
  seal_no             varchar(20) NOT NULL,
  tare_weight_kg      numeric(7,0)  NOT NULL CHECK (tare_weight_kg > 0),
  cargo_weight_kg     numeric(10,2) NOT NULL CHECK (cargo_weight_kg > 0),
  cargo_volume_cbm    numeric(6,2)  CHECK (cargo_volume_cbm > 0),
  plate_max_gross_kg  numeric(7,0)  CHECK (plate_max_gross_kg > 0),                          -- CSC plate
  gate_out_date       date,
  empty_return_date   date,
  PRIMARY KEY (shipment_id, container_no),
  CHECK (empty_return_date IS NULL OR (gate_out_date IS NOT NULL AND empty_return_date >= gate_out_date))
);

CREATE TABLE shipment_status_log (
  log_id      serial PRIMARY KEY,
  shipment_id int NOT NULL REFERENCES shipment,
  from_status varchar(30),
  to_status   varchar(30) NOT NULL,
  changed_by  int NOT NULL REFERENCES employee,
  changed_on  timestamp NOT NULL DEFAULT now(),
  CHECK (from_status IS DISTINCT FROM to_status)
);

CREATE TABLE shipment_party (
  shipment_id int REFERENCES shipment,
  party_id    int REFERENCES party,
  role        varchar(15) CHECK (role IN
              ('Shipper','Consignee','Beneficiary','MBL Agent','Notify Party','Transporter')),
  PRIMARY KEY (shipment_id, party_id, role)
);

CREATE TABLE shipment_item (
  shipment_item_id serial PRIMARY KEY,
  shipment_id      int NOT NULL REFERENCES shipment,
  hs_code          varchar(12) NOT NULL REFERENCES hs_code,
  description      varchar(150) NOT NULL,
  qty              numeric(14,3) NOT NULL CHECK (qty > 0),
  uom              varchar(10) NOT NULL DEFAULT 'KG',
  unit_price       numeric(14,4) NOT NULL CHECK (unit_price >= 0),
  currency_code    char(3) NOT NULL REFERENCES currency,
  packages_count   int CHECK (packages_count > 0),
  package_type     varchar(30),
  gross_weight_kg  numeric(12,2) CHECK (gross_weight_kg > 0),
  net_weight_kg    numeric(12,2) CHECK (net_weight_kg > 0),
  volume_cbm       numeric(10,3) CHECK (volume_cbm > 0),
  CHECK (net_weight_kg IS NULL OR gross_weight_kg IS NULL OR net_weight_kg <= gross_weight_kg)
);

CREATE TABLE shipment_checklist (
  checklist_id serial PRIMARY KEY,
  shipment_id  int NOT NULL REFERENCES shipment,
  requirement  varchar(60) NOT NULL,
  status       varchar(12) NOT NULL DEFAULT 'Required' CHECK (status IN ('Required','Received','Not Required')),
  UNIQUE (shipment_id, requirement)
);

CREATE TABLE shipment_document (
  document_id      serial PRIMARY KEY,
  shipment_id      int NOT NULL REFERENCES shipment,
  doc_type         varchar(30) NOT NULL CHECK (doc_type IN
                   ('Master BL','House BL','Air Waybill','Commercial Invoice','Packing List',
                    'Import Permit','Phytosanitary Certificate','LC','Authority Letter','Other')),
  doc_number       varchar(50) NOT NULL,
  issue_date       date NOT NULL,
  file_url         varchar(255) NOT NULL,
  received_on      date NOT NULL,
  review_status    varchar(12) NOT NULL DEFAULT 'Pending' CHECK (review_status IN ('Pending','Verified','Discrepancy')),
  discrepancy_note text,
  reviewed_by      int REFERENCES employee,
  reviewed_on      date,
  UNIQUE (shipment_id, doc_type, doc_number),
  CHECK (review_status <> 'Discrepancy' OR discrepancy_note IS NOT NULL),          -- BR8
  CHECK (review_status = 'Pending' OR (reviewed_by IS NOT NULL AND reviewed_on IS NOT NULL)),
  CHECK (received_on >= issue_date)
);

-- =====================================================================
-- E. COMMERCIAL DOCUMENTS
-- =====================================================================
CREATE TABLE document_header (
  doc_id             serial PRIMARY KEY,
  doc_type           varchar(25) NOT NULL CHECK (doc_type IN
                     ('QUOTATION','SALES_ORDER','DELIVERY_NOTE','SALES_INVOICE',
                      'PURCHASE_ORDER','PURCHASE_RECEIPT','PURCHASE_INVOICE',
                      'PURCHASE_DELIVERY_ORDER','EXPENSE_CLAIM')),
  doc_family         varchar(10) NOT NULL,
  doc_no             varchar(40) NOT NULL UNIQUE,
  series_code        varchar(20) NOT NULL,
  doc_date           date NOT NULL,
  due_date           date,
  shipment_id        int REFERENCES shipment,
  party_id           int REFERENCES party,
  branch_id          int NOT NULL REFERENCES branch,
  currency_code      char(3) NOT NULL DEFAULT 'PKR' REFERENCES currency,
  exchange_rate      numeric(12,4) NOT NULL DEFAULT 1 CHECK (exchange_rate > 0),
  payment_terms_days smallint CHECK (payment_terms_days >= 0),
  status             varchar(12) NOT NULL DEFAULT 'Draft' CHECK (status IN ('Draft','Submitted','Cancelled')),
  source_doc_id      int REFERENCES document_header,
  remarks            text,
  UNIQUE (doc_id, doc_type),
  FOREIGN KEY (series_code, doc_type) REFERENCES number_series (series_code, doc_type),
  -- family derived from type, enforced without a trigger
  CHECK ( (doc_family = 'SALES'    AND doc_type IN ('QUOTATION','SALES_ORDER','DELIVERY_NOTE','SALES_INVOICE'))
       OR (doc_family = 'PURCHASE' AND doc_type IN ('PURCHASE_ORDER','PURCHASE_RECEIPT','PURCHASE_INVOICE','PURCHASE_DELIVERY_ORDER'))
       OR (doc_family = 'EXPENSE'  AND doc_type = 'EXPENSE_CLAIM') ),
  CHECK (doc_type = 'EXPENSE_CLAIM' OR (shipment_id IS NOT NULL AND party_id IS NOT NULL)),
  CHECK (due_date IS NULL OR due_date >= doc_date),
  CHECK (source_doc_id IS NULL OR source_doc_id <> doc_id),
  CHECK (currency_code <> 'PKR' OR exchange_rate = 1)
);
-- BR16 "at most one bill per shipment" declaratively
CREATE UNIQUE INDEX uq_one_bill_per_shipment ON document_header (shipment_id)
  WHERE doc_type = 'SALES_INVOICE' AND status <> 'Cancelled';

-- Subtypes: each repeats the discriminator and references (doc_id, doc_type),
-- so a header can only ever have the subtype row that matches it.
CREATE TABLE quotation (
  doc_id                  int PRIMARY KEY,
  doc_type                varchar(25) NOT NULL DEFAULT 'QUOTATION' CHECK (doc_type = 'QUOTATION'),
  demand_format           varchar(25) NOT NULL CHECK (demand_format IN ('Duty Demand','Demand Letter','Duty Assessment Sheet')),
  version                 smallint NOT NULL DEFAULT 1 CHECK (version >= 1),
  valid_till              date,
  freight_usd             numeric(15,2) NOT NULL DEFAULT 0 CHECK (freight_usd >= 0),
  insurance_percent       numeric(5,2)  NOT NULL DEFAULT 1 CHECK (insurance_percent BETWEEN 0 AND 100),
  landing_percent         numeric(5,2)  NOT NULL DEFAULT 1 CHECK (landing_percent BETWEEN 0 AND 100),
  valuation_exchange_rate numeric(12,4) NOT NULL CHECK (valuation_exchange_rate > 0),
  charges_exchange_rate   numeric(12,4) CHECK (charges_exchange_rate > 0),
  pay_order_favour        varchar(150),
  coc_note                varchar(100),
  FOREIGN KEY (doc_id, doc_type) REFERENCES document_header (doc_id, doc_type)
);

CREATE TABLE sales_order (
  doc_id       int PRIMARY KEY,
  doc_type     varchar(25) NOT NULL DEFAULT 'SALES_ORDER' CHECK (doc_type = 'SALES_ORDER'),
  confirmed_on date,
  FOREIGN KEY (doc_id, doc_type) REFERENCES document_header (doc_id, doc_type)
);

CREATE TABLE purchase_delivery_order (   -- the shipping line's DO
  doc_id      int PRIMARY KEY,
  doc_type    varchar(25) NOT NULL DEFAULT 'PURCHASE_DELIVERY_ORDER' CHECK (doc_type = 'PURCHASE_DELIVERY_ORDER'),
  do_number   varchar(40) NOT NULL UNIQUE,
  issued_on   date NOT NULL,
  received_on date,
  CHECK (received_on IS NULL OR received_on >= issued_on),
  FOREIGN KEY (doc_id, doc_type) REFERENCES document_header (doc_id, doc_type)
);

CREATE TABLE delivery_note (
  doc_id                int PRIMARY KEY,
  doc_type              varchar(25) NOT NULL DEFAULT 'DELIVERY_NOTE' CHECK (doc_type = 'DELIVERY_NOTE'),
  delivered_on          date NOT NULL,
  delivery_order_doc_id int REFERENCES purchase_delivery_order,
  FOREIGN KEY (doc_id, doc_type) REFERENCES document_header (doc_id, doc_type)
);

CREATE TABLE sales_invoice (
  doc_id           int PRIMARY KEY,
  doc_type         varchar(25) NOT NULL DEFAULT 'SALES_INVOICE' CHECK (doc_type = 'SALES_INVOICE'),
  quotation_doc_id int REFERENCES quotation,
  FOREIGN KEY (doc_id, doc_type) REFERENCES document_header (doc_id, doc_type)
);

CREATE TABLE purchase_order (
  doc_id       int PRIMARY KEY,
  doc_type     varchar(25) NOT NULL DEFAULT 'PURCHASE_ORDER' CHECK (doc_type = 'PURCHASE_ORDER'),
  required_by  date,
  supplier_ref varchar(40),
  apply_tds    boolean NOT NULL DEFAULT false,
  FOREIGN KEY (doc_id, doc_type) REFERENCES document_header (doc_id, doc_type)
);

CREATE TABLE purchase_receipt (
  doc_id       int PRIMARY KEY,
  doc_type     varchar(25) NOT NULL DEFAULT 'PURCHASE_RECEIPT' CHECK (doc_type = 'PURCHASE_RECEIPT'),
  received_on  date NOT NULL,
  supplier_ref varchar(40),
  FOREIGN KEY (doc_id, doc_type) REFERENCES document_header (doc_id, doc_type)
);

CREATE TABLE purchase_invoice (
  doc_id                int PRIMARY KEY,
  doc_type              varchar(25) NOT NULL DEFAULT 'PURCHASE_INVOICE' CHECK (doc_type = 'PURCHASE_INVOICE'),
  supplier_invoice_no   varchar(40) NOT NULL,
  supplier_invoice_date date NOT NULL,
  withholding_amount    numeric(15,2) NOT NULL DEFAULT 0 CHECK (withholding_amount >= 0),
  FOREIGN KEY (doc_id, doc_type) REFERENCES document_header (doc_id, doc_type)
);

CREATE TABLE expense_claim (
  doc_id          int PRIMARY KEY,
  doc_type        varchar(25) NOT NULL DEFAULT 'EXPENSE_CLAIM' CHECK (doc_type = 'EXPENSE_CLAIM'),
  employee_id     int NOT NULL REFERENCES employee,
  claim_date      date NOT NULL,
  approved_by     int REFERENCES employee,
  approval_status varchar(10) NOT NULL DEFAULT 'Draft' CHECK (approval_status IN ('Draft','Approved','Paid')),
  CHECK (approval_status = 'Draft' OR approved_by IS NOT NULL),
  CHECK (approved_by IS NULL OR approved_by <> employee_id),       -- no self-approval
  FOREIGN KEY (doc_id, doc_type) REFERENCES document_header (doc_id, doc_type)
);

-- =====================================================================
-- F. LINES, CALCULATIONS AND PAYMENTS
-- =====================================================================
CREATE TABLE doc_line (
  line_id           serial PRIMARY KEY,
  doc_id            int NOT NULL REFERENCES document_header,
  line_no           smallint NOT NULL CHECK (line_no > 0),
  item_id           int NOT NULL REFERENCES item,
  shipment_item_id  int REFERENCES shipment_item,
  container_no      varchar(11),
  payee_supplier_id int REFERENCES supplier,
  entered_by        int NOT NULL REFERENCES employee,
  description       varchar(255) NOT NULL,
  qty               numeric(12,3) NOT NULL DEFAULT 1 CHECK (qty > 0),
  uom               varchar(10) NOT NULL DEFAULT 'Unit',
  rate              numeric(15,2) NOT NULL CHECK (rate >= 0),
  amount            numeric(15,2) GENERATED ALWAYS AS (round(qty * rate, 2)) STORED,
  tax_rate_id       int REFERENCES tax_rate,
  tax_amount        numeric(15,2) NOT NULL DEFAULT 0 CHECK (tax_amount >= 0),
  receipt_url       varchar(255),
  incurred_on       date,
  UNIQUE (doc_id, line_no),
  CHECK (tax_rate_id IS NOT NULL OR tax_amount = 0)
);

CREATE TABLE doc_line_breakup (
  breakup_id    serial PRIMARY KEY,
  line_id       int NOT NULL REFERENCES doc_line,
  component     varchar(60) NOT NULL,
  container_no  varchar(11),
  qty           numeric(12,3) NOT NULL CHECK (qty > 0),
  unit_rate     numeric(15,4) NOT NULL CHECK (unit_rate >= 0),
  currency_code char(3) NOT NULL REFERENCES currency,
  exchange_rate numeric(12,4) NOT NULL DEFAULT 1 CHECK (exchange_rate > 0),
  amount_pkr    numeric(15,2) GENERATED ALWAYS AS (round(qty * unit_rate * exchange_rate, 2)) STORED
);

CREATE TABLE doc_link (
  from_line_id    int REFERENCES doc_line,
  to_line_id      int REFERENCES doc_line,
  qty_transferred numeric(12,3) NOT NULL CHECK (qty_transferred > 0),
  PRIMARY KEY (from_line_id, to_line_id),
  CHECK (from_line_id <> to_line_id)
);

CREATE TABLE doc_item_calc (
  calc_id          serial PRIMARY KEY,
  doc_id           int NOT NULL,
  doc_type         varchar(25) NOT NULL CHECK (doc_type IN ('QUOTATION','SALES_INVOICE')),
  shipment_item_id int NOT NULL REFERENCES shipment_item,
  cfr_usd          numeric(15,2) NOT NULL DEFAULT 0 CHECK (cfr_usd >= 0),
  freight_usd      numeric(15,2) NOT NULL DEFAULT 0 CHECK (freight_usd >= 0),
  insured_usd      numeric(15,2) NOT NULL DEFAULT 0 CHECK (insured_usd >= 0),
  landing_usd      numeric(15,2) NOT NULL DEFAULT 0 CHECK (landing_usd >= 0),
  import_value_pkr numeric(15,2) NOT NULL DEFAULT 0 CHECK (import_value_pkr >= 0),
  cd_pkr           numeric(15,2) NOT NULL DEFAULT 0 CHECK (cd_pkr >= 0),
  acd_pkr          numeric(15,2) NOT NULL DEFAULT 0 CHECK (acd_pkr >= 0),
  st_pkr           numeric(15,2) NOT NULL DEFAULT 0 CHECK (st_pkr >= 0),
  it_pkr           numeric(15,2) NOT NULL DEFAULT 0 CHECK (it_pkr >= 0),
  excise_pkr       numeric(15,2) NOT NULL DEFAULT 0 CHECK (excise_pkr >= 0),
  total_duty_pkr   numeric(15,2) NOT NULL DEFAULT 0,
  UNIQUE (doc_id, shipment_item_id),
  FOREIGN KEY (doc_id, doc_type) REFERENCES document_header (doc_id, doc_type),
  CHECK (total_duty_pkr = cd_pkr + acd_pkr + st_pkr + it_pkr + excise_pkr)        -- snapshot is consistent
);

CREATE TABLE excise_calc (
  quotation_id       int PRIMARY KEY REFERENCES quotation,
  assessed_value_pkr numeric(15,2) NOT NULL CHECK (assessed_value_pkr >= 0),
  excise_rate        numeric(5,2)  NOT NULL CHECK (excise_rate BETWEEN 0 AND 100),
  actual_excise_pkr  numeric(15,2) NOT NULL CHECK (actual_excise_pkr >= 0),
  sd_charges_pkr     numeric(15,2) NOT NULL DEFAULT 0 CHECK (sd_charges_pkr >= 0),
  stamp_charges_pkr  numeric(15,2) NOT NULL DEFAULT 0 CHECK (stamp_charges_pkr >= 0)
);

CREATE TABLE payment (
  payment_id      serial PRIMARY KEY,
  payment_kind    varchar(10) NOT NULL CHECK (payment_kind IN ('Receipt','Payment')),
  party_id        int NOT NULL REFERENCES party,
  bank_account_id int REFERENCES bank_account,
  method          varchar(15) NOT NULL CHECK (method IN
                  ('Cash','Bank Transfer','Cheque','Pay Order','Demand Draft','PSID Online')),
  instrument_no   varchar(40),
  currency_code   char(3) NOT NULL DEFAULT 'PKR' REFERENCES currency,
  exchange_rate   numeric(12,4) NOT NULL DEFAULT 1 CHECK (exchange_rate > 0),
  amount          numeric(15,2) NOT NULL CHECK (amount > 0),
  paid_on         date NOT NULL,
  CHECK ((method = 'Cash') = (bank_account_id IS NULL)),
  CHECK (method IN ('Cash','Bank Transfer') OR instrument_no IS NOT NULL),
  CHECK (currency_code <> 'PKR' OR exchange_rate = 1)
);

CREATE TABLE payment_allocation (
  payment_id       int REFERENCES payment,
  line_id          int REFERENCES doc_line,
  allocated_amount numeric(15,2) NOT NULL CHECK (allocated_amount > 0),
  PRIMARY KEY (payment_id, line_id)
);

-- =====================================================================
-- TRIGGERS for rules that span tables
-- =====================================================================

-- BR1  customers need an NTN
CREATE FUNCTION trg_customer_ntn() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF (SELECT ntn FROM party WHERE party_id = NEW.party_id) IS NULL THEN
    RAISE EXCEPTION 'BR1: customer % has no NTN', NEW.party_id;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER customer_ntn BEFORE INSERT OR UPDATE ON customer
  FOR EACH ROW EXECUTE FUNCTION trg_customer_ntn();

-- BR4 + port kind must suit the mode
CREATE FUNCTION trg_shipment_open() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE c record; bad int;
BEGIN
  IF TG_OP = 'INSERT' THEN
    SELECT k.start_date, k.end_date, k.status AS k_status, cu.status AS cu_status
      INTO c FROM contract k JOIN customer cu ON cu.party_id = k.customer_id
     WHERE k.contract_id = NEW.contract_id;
    IF c.k_status <> 'Active' OR current_date NOT BETWEEN c.start_date AND c.end_date THEN
      RAISE EXCEPTION 'BR4: contract % is not active today', NEW.contract_id;
    END IF;
    IF c.cu_status <> 'Active' THEN
      RAISE EXCEPTION 'BR4: customer is blacklisted';
    END IF;
  END IF;
  SELECT count(*) INTO bad FROM port p
   WHERE p.port_id IN (NEW.origin_port_id, NEW.dest_port_id)
     AND ((NEW.mode = 'Air' AND p.port_kind <> 'Air') OR (NEW.mode = 'Ocean' AND p.port_kind = 'Air'));
  IF bad > 0 THEN
    RAISE EXCEPTION 'Port kind does not match shipment mode %', NEW.mode;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER shipment_open BEFORE INSERT OR UPDATE OF contract_id, origin_port_id, dest_port_id, mode
  ON shipment FOR EACH ROW EXECUTE FUNCTION trg_shipment_open();

-- BR6, BR9, BR12, BR16 (Billed needs a submitted invoice), gate-out and DO gates on status changes
CREATE FUNCTION trg_shipment_status() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE new_seq int; old_seq int; n int;
BEGIN
  IF NEW.status = OLD.status THEN RETURN NEW; END IF;
  SELECT seq_no INTO new_seq FROM shipment_status WHERE direction = NEW.direction AND status = NEW.status;
  SELECT seq_no INTO old_seq FROM shipment_status WHERE direction = OLD.direction AND status = OLD.status;
  IF new_seq <> old_seq + 1 THEN
    RAISE EXCEPTION 'Status must move one step forward (% -> %)', OLD.status, NEW.status;
  END IF;

  IF NEW.status = 'Demand Sent' THEN                                   -- BR6
    SELECT count(DISTINCT CASE WHEN doc_type IN ('Master BL','House BL','Air Waybill') THEN 'BL' ELSE doc_type END)
      INTO n FROM shipment_document
     WHERE shipment_id = NEW.shipment_id AND review_status = 'Verified'
       AND doc_type IN ('Master BL','House BL','Air Waybill','Commercial Invoice','Packing List');
    IF n < 3 THEN RAISE EXCEPTION 'BR6: BL/AWB, invoice and packing list must be Verified'; END IF;
  ELSIF NEW.status = 'GD Filed' AND NEW.gd_number IS NULL THEN       -- BR9
    RAISE EXCEPTION 'BR9: record the GD number first';
  ELSIF NEW.status = 'DO Obtained' AND NOT EXISTS (
        SELECT 1 FROM document_header h JOIN purchase_delivery_order d USING (doc_id)
         WHERE h.shipment_id = NEW.shipment_id AND d.received_on IS NOT NULL) THEN
    RAISE EXCEPTION 'Shipping-line delivery order not received';
  ELSIF NEW.status IN ('Gate Out', 'Arrived at Destination') AND EXISTS (
        SELECT 1 FROM container WHERE shipment_id = NEW.shipment_id AND gate_out_date IS NULL) THEN
    RAISE EXCEPTION 'Every container needs a gate-out date';
  ELSIF NEW.status = 'Billed' AND NOT EXISTS (                         -- BR16: no bill, no Billed
        SELECT 1 FROM document_header
         WHERE shipment_id = NEW.shipment_id AND doc_type = 'SALES_INVOICE' AND status = 'Submitted') THEN
    RAISE EXCEPTION 'BR16: raise and submit the sales invoice before moving to Billed';
  ELSIF NEW.status = 'Closed' AND EXISTS (                             -- BR12
        SELECT 1 FROM container WHERE shipment_id = NEW.shipment_id AND empty_return_date IS NULL) THEN
    RAISE EXCEPTION 'BR12: containers still unreturned';
  END IF;
  IF OLD.gd_number IS NULL AND NEW.gd_number IS NOT NULL AND new_seq < 5 THEN
    RAISE EXCEPTION 'BR9: GD number is set only at GD Filed';
  END IF;

  INSERT INTO shipment_status_log (shipment_id, from_status, to_status, changed_by)
  VALUES (NEW.shipment_id, OLD.status, NEW.status,
          current_setting('mccms.employee_id')::int);   -- app sets this per session
  RETURN NEW;
END $$;
CREATE TRIGGER shipment_status BEFORE UPDATE OF status ON shipment
  FOR EACH ROW EXECUTE FUNCTION trg_shipment_status();

-- Container weights and volume against the container type
CREATE FUNCTION trg_container_limits() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE t container_type; max_gross numeric;
BEGIN
  SELECT * INTO t FROM container_type WHERE container_type_code = NEW.container_type_code;
  IF NEW.tare_weight_kg NOT BETWEEN t.tare_min_kg AND t.tare_max_kg THEN
    RAISE EXCEPTION 'Tare % kg outside % range (% to % kg)', NEW.tare_weight_kg, t.container_type_code, t.tare_min_kg, t.tare_max_kg;
  END IF;
  IF NEW.plate_max_gross_kg IS NOT NULL
     AND NEW.plate_max_gross_kg NOT BETWEEN t.gross_min_kg AND t.gross_max_kg THEN
    RAISE EXCEPTION 'Plate max gross outside % range', t.container_type_code;
  END IF;
  max_gross := coalesce(NEW.plate_max_gross_kg, t.gross_max_kg);
  IF NEW.cargo_weight_kg > t.payload_max_kg THEN
    RAISE EXCEPTION 'Cargo % kg exceeds % payload limit % kg', NEW.cargo_weight_kg, t.container_type_code, t.payload_max_kg;
  END IF;
  IF NEW.tare_weight_kg + NEW.cargo_weight_kg > max_gross THEN
    RAISE EXCEPTION 'Gross (VGM) % kg exceeds max gross % kg', NEW.tare_weight_kg + NEW.cargo_weight_kg, max_gross;
  END IF;
  IF NEW.cargo_volume_cbm > t.volume_cbm THEN
    RAISE EXCEPTION 'Cargo % CBM exceeds % capacity % CBM', NEW.cargo_volume_cbm, t.container_type_code, t.volume_cbm;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER container_limits BEFORE INSERT OR UPDATE ON container
  FOR EACH ROW EXECUTE FUNCTION trg_container_limits();

-- BR10  an FCL shipment carries at least one container (checked at commit)
CREATE FUNCTION trg_fcl_has_container() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE sid int := CASE WHEN TG_TABLE_NAME = 'fcl_shipment' THEN NEW.shipment_id ELSE OLD.shipment_id END;
BEGIN
  IF EXISTS (SELECT 1 FROM fcl_shipment WHERE shipment_id = sid)
     AND NOT EXISTS (SELECT 1 FROM container WHERE shipment_id = sid) THEN
    RAISE EXCEPTION 'BR10: FCL shipment % needs at least one container', sid;
  END IF;
  RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER fcl_has_container AFTER INSERT ON fcl_shipment
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION trg_fcl_has_container();
CREATE CONSTRAINT TRIGGER fcl_keeps_container AFTER DELETE ON container
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION trg_fcl_has_container();

-- LCL means less than a 20 ft load: volume and weight must stay under a 20GP
CREATE FUNCTION trg_lcl_limits() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE s record; t container_type;
BEGIN
  SELECT volume_cbm, gross_weight_kg INTO s FROM shipment WHERE shipment_id = NEW.shipment_id;
  SELECT * INTO t FROM container_type WHERE container_type_code = '20GP';
  IF s.volume_cbm IS NULL OR s.gross_weight_kg IS NULL THEN
    RAISE EXCEPTION 'LCL shipment needs volume_cbm and gross_weight_kg';
  END IF;
  IF s.volume_cbm >= t.volume_cbm OR s.gross_weight_kg >= t.payload_std_kg THEN
    RAISE EXCEPTION 'Cargo (% CBM, % kg) fills a 20 ft box; book it as FCL', s.volume_cbm, s.gross_weight_kg;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER lcl_limits BEFORE INSERT OR UPDATE ON lcl_shipment
  FOR EACH ROW EXECUTE FUNCTION trg_lcl_limits();

-- Header counterparty: sales -> customer, purchase -> supplier; quotation version unique per shipment
CREATE FUNCTION trg_doc_header() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.doc_family = 'SALES' AND NOT EXISTS (SELECT 1 FROM customer WHERE party_id = NEW.party_id) THEN
    RAISE EXCEPTION 'Sales document party must be a customer';
  ELSIF NEW.doc_family = 'PURCHASE' AND NOT EXISTS (SELECT 1 FROM supplier WHERE party_id = NEW.party_id) THEN
    RAISE EXCEPTION 'Purchase document party must be a supplier';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER doc_header BEFORE INSERT OR UPDATE ON document_header
  FOR EACH ROW EXECUTE FUNCTION trg_doc_header();

CREATE FUNCTION trg_quotation_version() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM quotation q
               JOIN document_header h  ON h.doc_id = q.doc_id
               JOIN document_header me ON me.doc_id = NEW.doc_id
              WHERE h.shipment_id = me.shipment_id AND q.version = NEW.version AND q.doc_id <> NEW.doc_id) THEN
    RAISE EXCEPTION 'Quotation version % already exists for this shipment', NEW.version;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER quotation_version BEFORE INSERT OR UPDATE ON quotation
  FOR EACH ROW EXECUTE FUNCTION trg_quotation_version();

-- BR16 bill only after Gate Out / Arrived at Destination
CREATE FUNCTION trg_sales_invoice() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE st varchar; dir varchar; gate_seq int;
BEGIN
  SELECT s.status, s.direction INTO st, dir FROM document_header h JOIN shipment s USING (shipment_id)
   WHERE h.doc_id = NEW.doc_id;
  SELECT seq_no INTO gate_seq FROM shipment_status
   WHERE direction = dir
     AND status = CASE WHEN dir = 'Export' THEN 'Arrived at Destination' ELSE 'Gate Out' END;
  IF (SELECT seq_no FROM shipment_status WHERE direction = dir AND status = st) < gate_seq THEN
    RAISE EXCEPTION 'BR16: bill only after departure/arrival stage (now %)', st;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER sales_invoice BEFORE INSERT ON sales_invoice
  FOR EACH ROW EXECUTE FUNCTION trg_sales_invoice();

CREATE FUNCTION trg_purchase_invoice_no() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM purchase_invoice p
               JOIN document_header h  ON h.doc_id = p.doc_id
               JOIN document_header me ON me.doc_id = NEW.doc_id
              WHERE h.party_id = me.party_id AND p.supplier_invoice_no = NEW.supplier_invoice_no
                AND p.doc_id <> NEW.doc_id) THEN
    RAISE EXCEPTION 'Supplier invoice % already entered', NEW.supplier_invoice_no;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER purchase_invoice_no BEFORE INSERT OR UPDATE ON purchase_invoice
  FOR EACH ROW EXECUTE FUNCTION trg_purchase_invoice_no();

-- DOC_LINE: container belongs to the header's shipment; BR14 payee rules
CREATE FUNCTION trg_doc_line() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE sid int; grp varchar;
BEGIN
  SELECT shipment_id INTO sid FROM document_header WHERE doc_id = NEW.doc_id;
  IF NEW.container_no IS NOT NULL AND NOT EXISTS
     (SELECT 1 FROM container WHERE shipment_id = sid AND container_no = NEW.container_no) THEN
    RAISE EXCEPTION 'Container % is not on this shipment', NEW.container_no;
  END IF;
  IF NEW.shipment_item_id IS NOT NULL AND NOT EXISTS
     (SELECT 1 FROM shipment_item WHERE shipment_item_id = NEW.shipment_item_id AND shipment_id = sid) THEN
    RAISE EXCEPTION 'Goods item is not on this shipment';
  END IF;
  SELECT item_group INTO grp FROM item WHERE item_id = NEW.item_id;
  IF grp = 'Agency Commission' AND NEW.payee_supplier_id IS NOT NULL THEN
    RAISE EXCEPTION 'BR14: agency commission has no outside payee';
  ELSIF grp IN ('Port','Shipping Line','Transport','Duty & Tax') AND NEW.payee_supplier_id IS NULL THEN
    RAISE EXCEPTION 'BR14: % line must name the supplier paid', grp;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER doc_line BEFORE INSERT OR UPDATE ON doc_line
  FOR EACH ROW EXECUTE FUNCTION trg_doc_line();

-- DOC_LINK: total transferred from a line cannot exceed its qty
CREATE FUNCTION trg_doc_link() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF (SELECT coalesce(sum(qty_transferred),0) FROM doc_link
       WHERE from_line_id = NEW.from_line_id AND to_line_id <> NEW.to_line_id) + NEW.qty_transferred
     > (SELECT qty FROM doc_line WHERE line_id = NEW.from_line_id) THEN
    RAISE EXCEPTION 'Transferred quantity exceeds source line quantity';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER doc_link BEFORE INSERT OR UPDATE ON doc_link
  FOR EACH ROW EXECUTE FUNCTION trg_doc_link();

-- PAYMENT: receipt -> customer, payment -> supplier
CREATE FUNCTION trg_payment_party() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.payment_kind = 'Receipt' AND NOT EXISTS (SELECT 1 FROM customer WHERE party_id = NEW.party_id) THEN
    RAISE EXCEPTION 'Receipts come from customers';
  ELSIF NEW.payment_kind = 'Payment' AND NOT EXISTS (SELECT 1 FROM supplier WHERE party_id = NEW.party_id) THEN
    RAISE EXCEPTION 'Payments go to suppliers';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER payment_party BEFORE INSERT OR UPDATE ON payment
  FOR EACH ROW EXECUTE FUNCTION trg_payment_party();

-- PAYMENT_ALLOCATION: family matches kind; totals within payment and line
CREATE FUNCTION trg_payment_alloc() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE kind varchar; fam varchar;
BEGIN
  SELECT payment_kind INTO kind FROM payment WHERE payment_id = NEW.payment_id;
  SELECT h.doc_family INTO fam FROM doc_line l JOIN document_header h USING (doc_id) WHERE l.line_id = NEW.line_id;
  IF (kind = 'Receipt') <> (fam = 'SALES') THEN
    RAISE EXCEPTION 'Receipts settle sales lines; payments settle purchase or expense lines';
  END IF;
  IF (SELECT coalesce(sum(allocated_amount),0) FROM payment_allocation
       WHERE payment_id = NEW.payment_id AND line_id <> NEW.line_id) + NEW.allocated_amount
     > (SELECT amount FROM payment WHERE payment_id = NEW.payment_id) THEN
    RAISE EXCEPTION 'Allocations exceed payment amount';
  END IF;
  IF (SELECT coalesce(sum(allocated_amount),0) FROM payment_allocation
       WHERE line_id = NEW.line_id AND payment_id <> NEW.payment_id) + NEW.allocated_amount
     > (SELECT amount + tax_amount FROM doc_line WHERE line_id = NEW.line_id) THEN
    RAISE EXCEPTION 'Allocations exceed line amount plus tax';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER payment_alloc BEFORE INSERT OR UPDATE ON payment_allocation
  FOR EACH ROW EXECUTE FUNCTION trg_payment_alloc();

-- =====================================================================
-- DERIVED VALUES (views, not columns)
-- =====================================================================
CREATE VIEW v_container AS
SELECT c.*, c.tare_weight_kg + c.cargo_weight_kg                        AS vgm_kg,
       coalesce(c.plate_max_gross_kg, t.gross_max_kg)
         - (c.tare_weight_kg + c.cargo_weight_kg)                       AS weight_headroom_kg,
       round(100 * c.cargo_volume_cbm / t.volume_cbm, 1)                AS volume_fill_pct
  FROM container c JOIN container_type t USING (container_type_code);

CREATE VIEW v_shipment_chargeable AS
SELECT s.shipment_id, s.mode, o.load_type,
       CASE WHEN s.mode = 'Air'      THEN greatest(s.gross_weight_kg, s.volume_cbm * 167)       -- kg
            WHEN o.load_type = 'LCL' THEN greatest(s.volume_cbm, s.gross_weight_kg / 1000)       -- W/M revenue tons
       END AS chargeable_qty,
       CASE WHEN s.mode = 'Air' THEN 'kg' WHEN o.load_type = 'LCL' THEN 'W/M' ELSE 'container' END AS charge_unit,
       (SELECT count(*) FROM container c WHERE c.shipment_id = s.shipment_id) AS containers
  FROM shipment s LEFT JOIN ocean_shipment o USING (shipment_id);

CREATE VIEW v_document_totals AS
SELECT h.doc_id, h.doc_no, sum(l.amount) AS subtotal, sum(l.tax_amount) AS tax_total,
       sum(l.amount + l.tax_amount) AS grand_total,
       sum(l.amount + l.tax_amount) - coalesce(sum(a.paid), 0) AS outstanding_amount
  FROM document_header h
  JOIN doc_line l USING (doc_id)
  LEFT JOIN (SELECT line_id, sum(allocated_amount) AS paid FROM payment_allocation GROUP BY line_id) a USING (line_id)
 GROUP BY h.doc_id, h.doc_no;

-- =====================================================================
-- STORED PROCEDURES (called from the application with CALL)
-- =====================================================================

-- 1. Move a shipment to its next lifecycle status.
--    The trigger trg_shipment_status still enforces the business gates (BR6, BR9, BR12...)
--    and writes shipment_status_log; this procedure picks the next status, checks that the
--    acting employee's team owns that stage (Management may do any stage) and sets the
--    session variable the trigger reads.
CREATE PROCEDURE sp_advance_shipment(p_shipment_id int, p_employee_id int)
LANGUAGE plpgsql AS $$
DECLARE
  v_dir varchar; v_status varchar; v_team varchar; v_next varchar; v_owner varchar;
BEGIN
  SELECT direction, status INTO v_dir, v_status
    FROM shipment WHERE shipment_id = p_shipment_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Shipment % does not exist', p_shipment_id;
  END IF;

  SELECT team INTO v_team FROM employee WHERE employee_id = p_employee_id AND is_active;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Employee % is not an active employee', p_employee_id;
  END IF;

  SELECT n.status, n.owning_team INTO v_next, v_owner
    FROM shipment_status c
    JOIN shipment_status n ON n.direction = c.direction AND n.seq_no = c.seq_no + 1
   WHERE c.direction = v_dir AND c.status = v_status;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Shipment is already at its last status (%)', v_status;
  END IF;

  IF v_team NOT IN (v_owner, 'Management') THEN
    RAISE EXCEPTION 'Moving to "%" is done by the % team', v_next, v_owner;
  END IF;

  PERFORM set_config('mccms.employee_id', p_employee_id::text, true);
  UPDATE shipment SET status = v_next WHERE shipment_id = p_shipment_id;
END $$;

-- 2. Raise the sales invoice (bill) for a shipment.
--    Takes the next number from number_series, copies the latest quotation's estimate lines
--    and duty calculation as the starting point, and returns the new doc_id in p_doc_id.
--    BR16 (only after Gate Out) and "one bill per shipment" are enforced by the trigger
--    trg_sales_invoice and the index uq_one_bill_per_shipment.
CREATE PROCEDURE sp_raise_invoice(p_shipment_id int, p_employee_id int, INOUT p_doc_id int)
LANGUAGE plpgsql AS $$
DECLARE
  v_ship record; v_series varchar; v_n int; v_doc_no varchar; v_quote int;
BEGIN
  SELECT s.job_no, s.branch_id, k.customer_id, k.payment_terms_days INTO v_ship
    FROM shipment s JOIN contract k USING (contract_id)
   WHERE s.shipment_id = p_shipment_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Shipment % does not exist', p_shipment_id;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM employee WHERE employee_id = p_employee_id AND is_active) THEN
    RAISE EXCEPTION 'Employee % is not an active employee', p_employee_id;
  END IF;

  -- next free invoice number (skips numbers already used, e.g. by seed data)
  SELECT series_code, next_number INTO v_series, v_n
    FROM number_series WHERE doc_type = 'SALES_INVOICE' ORDER BY series_code LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No number series is defined for SALES_INVOICE';
  END IF;
  LOOP
    v_doc_no := v_series || '-' || lpad(v_n::text, 4, '0');
    EXIT WHEN NOT EXISTS (SELECT 1 FROM document_header WHERE doc_no = v_doc_no);
    v_n := v_n + 1;
  END LOOP;
  UPDATE number_series SET next_number = v_n + 1
   WHERE series_code = v_series AND doc_type = 'SALES_INVOICE';

  -- latest non-cancelled quotation (demand) for this shipment, if any
  SELECT q.doc_id INTO v_quote
    FROM quotation q JOIN document_header h USING (doc_id)
   WHERE h.shipment_id = p_shipment_id AND h.status <> 'Cancelled'
   ORDER BY q.version DESC LIMIT 1;

  INSERT INTO document_header (doc_type, doc_family, doc_no, series_code, doc_date, due_date,
                               shipment_id, party_id, branch_id, currency_code, exchange_rate,
                               payment_terms_days, status, source_doc_id, remarks)
  VALUES ('SALES_INVOICE', 'SALES', v_doc_no, v_series, current_date,
          current_date + coalesce(v_ship.payment_terms_days, 0),
          p_shipment_id, v_ship.customer_id, v_ship.branch_id, 'PKR', 1,
          v_ship.payment_terms_days, 'Draft', v_quote, 'Invoice for ' || v_ship.job_no)
  RETURNING doc_id INTO p_doc_id;

  INSERT INTO sales_invoice (doc_id, doc_type, quotation_doc_id)
  VALUES (p_doc_id, 'SALES_INVOICE', v_quote);

  IF v_quote IS NOT NULL THEN
    INSERT INTO doc_line (doc_id, line_no, item_id, shipment_item_id, container_no, payee_supplier_id,
                          entered_by, description, qty, uom, rate, tax_rate_id, tax_amount, incurred_on)
    SELECT p_doc_id, line_no, item_id, shipment_item_id, container_no, payee_supplier_id,
           p_employee_id, description, qty, uom, rate, tax_rate_id, tax_amount, incurred_on
      FROM doc_line WHERE doc_id = v_quote ORDER BY line_no;

    INSERT INTO doc_item_calc (doc_id, doc_type, shipment_item_id, cfr_usd, freight_usd, insured_usd,
                               landing_usd, import_value_pkr, cd_pkr, acd_pkr, st_pkr, it_pkr,
                               excise_pkr, total_duty_pkr)
    SELECT p_doc_id, 'SALES_INVOICE', shipment_item_id, cfr_usd, freight_usd, insured_usd,
           landing_usd, import_value_pkr, cd_pkr, acd_pkr, st_pkr, it_pkr, excise_pkr, total_duty_pkr
      FROM doc_item_calc WHERE doc_id = v_quote;
  END IF;
END $$;

-- 3. Record a payment against a document and allocate it to the document's lines.
--    The payment kind comes from the document: sales documents take a Receipt from the
--    customer, purchase documents a Payment to the supplier. The amount is spread over the
--    lines in line order, oldest unpaid first. Returns the new payment_id in p_payment_id.
--    The triggers trg_payment_party and trg_payment_alloc check each insert.
CREATE PROCEDURE sp_record_payment(p_doc_id int, p_method varchar, p_instrument_no varchar,
                                   p_amount numeric, p_paid_on date, p_bank_account_id int,
                                   INOUT p_payment_id int)
LANGUAGE plpgsql AS $$
DECLARE
  v_doc record; v_owed numeric; v_left numeric; v_line record; v_part numeric;
BEGIN
  SELECT doc_family, party_id, currency_code, exchange_rate, status INTO v_doc
    FROM document_header WHERE doc_id = p_doc_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Document % does not exist', p_doc_id;
  END IF;
  IF v_doc.status <> 'Submitted' THEN
    RAISE EXCEPTION 'Only a submitted document can be paid (this one is %)', v_doc.status;
  END IF;
  IF v_doc.party_id IS NULL THEN
    RAISE EXCEPTION 'This document has no customer or supplier to pay';
  END IF;

  SELECT outstanding_amount INTO v_owed FROM v_document_totals WHERE doc_id = p_doc_id;
  IF v_owed IS NULL THEN
    RAISE EXCEPTION 'This document has no lines to pay';
  END IF;
  IF p_amount > v_owed THEN
    RAISE EXCEPTION 'Payment % is more than the outstanding amount %', p_amount, v_owed;
  END IF;

  INSERT INTO payment (payment_kind, party_id, bank_account_id, method, instrument_no,
                       currency_code, exchange_rate, amount, paid_on)
  VALUES (CASE WHEN v_doc.doc_family = 'SALES' THEN 'Receipt' ELSE 'Payment' END,
          v_doc.party_id, p_bank_account_id, p_method, p_instrument_no,
          v_doc.currency_code, v_doc.exchange_rate, p_amount, p_paid_on)
  RETURNING payment_id INTO p_payment_id;

  v_left := p_amount;
  FOR v_line IN
    SELECT l.line_id,
           l.amount + l.tax_amount - coalesce(sum(a.allocated_amount), 0) AS due
      FROM doc_line l LEFT JOIN payment_allocation a ON a.line_id = l.line_id
     WHERE l.doc_id = p_doc_id
     GROUP BY l.line_id, l.line_no, l.amount, l.tax_amount
    HAVING l.amount + l.tax_amount - coalesce(sum(a.allocated_amount), 0) > 0
     ORDER BY l.line_no
  LOOP
    v_part := least(v_left, v_line.due);
    INSERT INTO payment_allocation (payment_id, line_id, allocated_amount)
    VALUES (p_payment_id, v_line.line_id, v_part);
    v_left := v_left - v_part;
    EXIT WHEN v_left <= 0;
  END LOOP;
END $$;

-- =====================================================================
-- SEED DATA (PKR and USD only)
-- =====================================================================
INSERT INTO company (company_name, ntn) VALUES ('Maalbardaar Logistics', '0000000-0');

INSERT INTO container_type VALUES
 ('20GP','20 ft standard dry',      20, false, 2150, 2370, 21600, 28000, 24000, 30480, 33.2),
 ('40GP','40 ft standard dry',      40, false, 3720, 4000, 26480, 27600, 30480, 30480, 67.7),
 ('40HC','40 ft high cube dry',     40, true,  3730, 3950, 26700, 28550, 30480, 32500, 76.4);

-- Import: 10 stages
INSERT INTO shipment_status (direction, status, seq_no, owning_team) VALUES
 ('Import','Documents Received', 1,'CSM'),
 ('Import','Under Review',       2,'CSM'),
 ('Import','Demand Sent',        3,'CSM'),
 ('Import','Arrived at Port',    4,'CSM'),
 ('Import','GD Filed',           5,'Operations'),
 ('Import','Customs Cleared',    6,'Operations'),
 ('Import','DO Obtained',        7,'Operations'),
 ('Import','Gate Out',           8,'Field'),
 ('Import','Billed',             9,'Accounts'),
 ('Import','Closed',            10,'CSM');

-- Export: same 10-stage structure with outbound wording at stages 4 and 8
INSERT INTO shipment_status (direction, status, seq_no, owning_team) VALUES
 ('Export','Documents Received',        1,'CSM'),
 ('Export','Under Review',              2,'CSM'),
 ('Export','Demand Sent',               3,'CSM'),
 ('Export','Departed from Port of Origin',4,'CSM'),
 ('Export','GD Filed',                  5,'Operations'),
 ('Export','Customs Cleared',           6,'Operations'),
 ('Export','DO Obtained',               7,'Operations'),
 ('Export','Arrived at Destination',    8,'Field'),
 ('Export','Billed',                    9,'Accounts'),
 ('Export','Closed',                   10,'CSM');

INSERT INTO currency VALUES ('PKR','Pakistani Rupee',2), ('USD','US Dollar',2);

INSERT INTO exchange_rate (currency_code, rate_date, rate_to_pkr, rate_source) VALUES
 ('USD', CURRENT_DATE, 278.5000, 'NBP TT Selling');

COMMIT;