begin;

-- Biljetttaket är en datainvariant. Skrivbehörigheten för biljetttaket
-- kontrolleras av tabellens RLS, medan triggern behöver räkna alla
-- godkända tilldelningar även för en roll som bara har ticketing.write.
alter function private.guard_ticket_grant_limit() security definer;
revoke execute on function private.guard_ticket_grant_limit() from public, anon, authenticated;

-- Stöd för FK-kontroller vid radering av event och konton, samt för
-- referenser från växande historik-, transaktions- och arbetstabeller.
create index locations_event_fk_idx on core.locations (event_id);
create index role_assignments_event_fk_idx on core.role_assignments (event_id);
create index role_assignments_profile_fk_idx on core.role_assignments (profile_id);
create index role_assignments_role_fk_idx on core.role_assignments (role_id);
create index news_articles_event_fk_idx on cms.news_articles (event_id);
create index request_items_request_fk_idx on bar.request_items (request_id);
create index kitchen_orders_event_fk_idx on bar.kitchen_orders (event_id);
create index sponsor_versions_package_fk_idx on cms.sponsor_versions (event_id, package_id);
create index sponsor_deals_company_fk_idx on sponsor.sponsor_deals (event_id, company_id);
create index sponsor_activities_deal_fk_idx on sponsor.sponsor_activities (event_id, deal_id);
create index deal_stage_history_deal_fk_idx on sponsor.deal_stage_history (event_id, deal_id);
create index deal_items_deal_fk_idx on sponsor.deal_items (event_id, deal_id);
create index accounting_sync_log_invoice_fk_idx on sponsor.accounting_sync_log (event_id, invoice_id);
create index availability_windows_block_fk_idx on staff.availability_windows (event_id, block_id);
create index staff_members_user_fk_idx on staff.staff_members (user_id);
create index admin_actions_event_fk_idx on ticketing.admin_actions (pretix_event_id);
create index integration_jobs_replacement_fk_idx on ticketing.integration_jobs (replacement_id);
create index integration_log_job_fk_idx on ticketing.integration_log (job_id);
create index ticket_grants_item_fk_idx on ticketing.ticket_grants (pretix_event_id, pretix_item_id);
create index trucks_pretix_event_fk_idx on truck.trucks (pretix_event_id, event_id);

-- Behåll befintlig täckning för sökningar på order_id och lägg till hela FK:n.
create index pretix_positions_order_fk_idx on ticketing.pretix_order_positions (order_id, pretix_event_id);
drop index ticketing.pretix_positions_order;

commit;
