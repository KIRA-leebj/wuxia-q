$s = Get-Content (Join-Path (Split-Path -Parent $PSScriptRoot) 'decomp\cfg\strings.json') -Raw -Encoding UTF8 | ConvertFrom-Json
foreach ($k in @('str_biguan_des1', 'str_biguan_des2', 'str_biguan_des3', 'str_biguan_des21', 'ext_add_1', 'ext_add_2', 'ext_add_3', 'str_qianli_des', 'str_qianli', 'str_biguan_potential', 'str_potential')) {
  "$k = " + $s.$k
}
