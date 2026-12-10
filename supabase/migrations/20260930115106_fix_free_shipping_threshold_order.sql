do $$
declare
  r record;
  d text;
  old_shipping text := E'  v_shipping := greatest(coalesce(v_shipping,20),0);\n  if v_subtotal >= 160 then\n    v_shipping := 0;\n  end if;\n\n  for v_item in select * from jsonb_array_elements(p_items) loop';
  new_shipping text := E'  v_shipping := greatest(coalesce(v_shipping,20),0);\n\n  for v_item in select * from jsonb_array_elements(p_items) loop';
  subtotal_marker text := E'    v_subtotal := v_subtotal + (v_price * v_qty);\n  end loop;';
  subtotal_replacement text := E'    v_subtotal := v_subtotal + (v_price * v_qty);\n  end loop;\n\n  if v_subtotal >= 160 then\n    v_shipping := 0;\n  end if;';
begin
  for r in
    select p.oid
    from pg_proc p
    join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public'
      and p.proname='place_cod_order'
  loop
    d := pg_get_functiondef(r.oid);
    if position(old_shipping in d)=0 then
      raise exception 'Expected free-shipping block not found in place_cod_order overload %', r.oid::regprocedure;
    end if;
    d := replace(d, old_shipping, new_shipping);
    if position(subtotal_marker in d)=0 then
      raise exception 'Expected subtotal loop marker not found in place_cod_order overload %', r.oid::regprocedure;
    end if;
    d := replace(d, subtotal_marker, subtotal_replacement);
    execute d;
  end loop;
end $$;