-- Apply to the company Sese database after importing the catalog and editorial objects.
do $$
declare
  source_prefix constant text := 'https://ujclifehtfrxtrijlaia.supabase.co/storage/v1/object/public/editorial/';
  company_prefix constant text := 'https://yypzjpoclkaoxpnawuoj.supabase.co/storage/v1/object/public/editorial/';
begin
  update public.catalog set image_url = company_prefix || substr(image_url, length(source_prefix) + 1)
    where starts_with(image_url, source_prefix);
  update public.catalog set media_url = company_prefix || substr(media_url, length(source_prefix) + 1)
    where starts_with(media_url, source_prefix);
end;
$$;
