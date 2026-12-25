
insert into identity.role_permissions(role_id,permission_id)
select r.role_id,p.permission_id from identity.roles r cross join identity.permissions p
where r.role_code='HR_MANAGER' and p.permission_code='identity.users.invite' and p.is_active
on conflict do nothing;
