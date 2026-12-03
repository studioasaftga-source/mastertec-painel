$ErrorActionPreference = 'Stop'

$arquivo = 'C:\Users\Monica\masterTec\src\pages\ordens\DetalhesOrdem.tsx'

if (-not (Test-Path -LiteralPath $arquivo -PathType Leaf)) {
    throw "Arquivo não encontrado: $arquivo"
}

$bytesOriginais = [System.IO.File]::ReadAllBytes($arquivo)
$temBOMUtf8 = ($bytesOriginais.Length -ge 3 -and
    $bytesOriginais[0] -eq 0xEF -and
    $bytesOriginais[1] -eq 0xBB -and
    $bytesOriginais[2] -eq 0xBF)

$encoding = [System.Text.UTF8Encoding]::new($temBOMUtf8)
$conteudoOriginal = [System.IO.File]::ReadAllText($arquivo)
$usaCRLF = $conteudoOriginal.Contains("`r`n")
$conteudo = $conteudoOriginal -replace "`r`n", "`n"

function Substituir-ExatamenteUmaVez {
    param(
        [string]$Texto,
        [string]$Antigo,
        [string]$Novo,
        [string]$Descricao
    )

    $quantidade = [regex]::Matches($Texto, [regex]::Escape($Antigo)).Count
    if ($quantidade -ne 1) {
        throw "Não foi possível localizar exatamente uma ocorrência de: $Descricao. Encontradas: $quantidade. Nenhum arquivo foi alterado."
    }

    return $Texto.Replace($Antigo, $Novo)
}

# 1. Estado separado para a comissão desta O.S.
$antigo = "  const [descontoPercentual, setDescontoPercentual] = useState('0')"
$novo = $antigo + "`n  const [comissaoPercentual, setComissaoPercentual] = useState('0')"
$conteudo = Substituir-ExatamenteUmaVez $conteudo $antigo $novo 'estado do percentual de desconto'

# 2. Prévia da comissão usando o percentual editável da própria O.S.
$antigo = @'
  const comissaoEdicao = useMemo(() => {
    const percentual = Number(ordem?.percentual_comissao ?? 0)
    return (servicosLiquidosEdicao * percentual) / 100
  }, [ordem?.percentual_comissao, servicosLiquidosEdicao])
'@
$novo = @'
  const comissaoEdicao = useMemo(() => {
    const percentual = converterValorNumerico(comissaoPercentual)
    return (servicosLiquidosEdicao * percentual) / 100
  }, [comissaoPercentual, servicosLiquidosEdicao])
'@
$conteudo = Substituir-ExatamenteUmaVez $conteudo $antigo $novo 'cálculo da prévia da comissão'

# 3. Ao iniciar a edição, carregar o percentual atual da O.S.
$antigo = "    setDescontoPercentual(valorParaInput(ordem.percentual_desconto ?? 0))"
$novo = $antigo + "`n    setComissaoPercentual(valorParaInput(ordem.percentual_comissao ?? 0))"
$conteudo = Substituir-ExatamenteUmaVez $conteudo $antigo $novo 'inicialização dos percentuais ao editar'

# 4. Ao cancelar, descartar a alteração de comissão ainda não salva.
$antigo = @'
  function cancelarEdicao() {
    setModoEdicao(false)
    setLinhas([])
    setDescontoPercentual('0')
    setNovaDescricao('')
'@
$novo = @'
  function cancelarEdicao() {
    setModoEdicao(false)
    setLinhas([])
    setDescontoPercentual('0')
    setComissaoPercentual(valorParaInput(ordem?.percentual_comissao ?? 0))
    setNovaDescricao('')
'@
$conteudo = Substituir-ExatamenteUmaVez $conteudo $antigo $novo 'cancelamento da edição'

# 5. Validar o percentual digitado antes de gravar.
$antigo = "      const descontoNumero = Math.min(100, Math.max(0, converterValorNumerico(descontoPercentual)))"
$novo = @'
      const descontoNumero = Math.min(100, Math.max(0, converterValorNumerico(descontoPercentual)))
      const comissaoNumero = converterValorNumerico(comissaoPercentual)
      if (!Number.isFinite(comissaoNumero) || comissaoNumero < 0 || comissaoNumero > 100) {
        throw new Error('A comissão desta O.S. deve estar entre 0% e 100%.')
      }
'@
$conteudo = Substituir-ExatamenteUmaVez $conteudo $antigo $novo 'validação da comissão'

# 6. Salvar o percentual somente na linha desta O.S.
$antigo = "          percentual_desconto: descontoNumero,"
$novo = $antigo + "`n          percentual_comissao: comissaoNumero,"
$conteudo = Substituir-ExatamenteUmaVez $conteudo $antigo $novo 'gravação do percentual de comissão na O.S.'

# 7. Após salvar, sincronizar o campo com o valor que voltou do banco.
$antigo = @'
      setOrdem(osAtualizada as OrdemServico)
      setModoEdicao(false)
      setLinhas([])
      setDescontoPercentual('0')
      setNovaDescricao('')
'@
$novo = @'
      setOrdem(osAtualizada as OrdemServico)
      setModoEdicao(false)
      setLinhas([])
      setDescontoPercentual('0')
      setComissaoPercentual(valorParaInput(osAtualizada.percentual_comissao ?? 0))
      setNovaDescricao('')
'@
$conteudo = Substituir-ExatamenteUmaVez $conteudo $antigo $novo 'limpeza dos campos após salvar'

# 8. Localizar e substituir apenas o cartão de desconto por dois cartões.
$marcador = 'DESCONTO NO SERVIÇO'
$indiceMarcador = $conteudo.IndexOf($marcador, [System.StringComparison]::Ordinal)
if ($indiceMarcador -lt 0) {
    throw 'O cartão DESCONTO NO SERVIÇO não foi localizado. Nenhum arquivo foi alterado.'
}

$abertura = '{modoEdicao && ('
$indiceInicio = $conteudo.LastIndexOf($abertura, $indiceMarcador, [System.StringComparison]::Ordinal)
if ($indiceInicio -lt 0) {
    throw 'Não foi possível localizar o início do bloco de edição do desconto. Nenhum arquivo foi alterado.'
}

$restante = $conteudo.Substring($indiceMarcador)
$fechamento = [regex]::Match($restante, '</div>\s*\)\}')
if (-not $fechamento.Success) {
    throw 'Não foi possível identificar o fechamento do bloco de desconto. Nenhum arquivo foi alterado.'
}

$indiceFim = $indiceMarcador + $fechamento.Index + $fechamento.Length
$blocoAntigo = $conteudo.Substring($indiceInicio, $indiceFim - $indiceInicio)
if (-not $blocoAntigo.Contains('value={descontoPercentual}') -or
    -not $blocoAntigo.Contains('setDescontoPercentual(event.target.value)')) {
    throw 'O bloco localizado não corresponde ao cartão de desconto esperado. Nenhum arquivo foi alterado.'
}

$inicioLinha = $conteudo.LastIndexOf("`n", $indiceInicio)
if ($inicioLinha -lt 0) { $inicioLinha = -1 }
$indentacao = $conteudo.Substring($inicioLinha + 1, $indiceInicio - ($inicioLinha + 1))

$linhasUI = @(
'{modoEdicao && ('
'  <div'
'    style={{'
'      marginTop: 18,'
"      display: 'grid',"
"      gridTemplateColumns: 'repeat(auto-fit, minmax(240px, 1fr))',"
'      gap: 12,'
'    }}'
'  >'
'    <div'
'      style={{'
"        display: 'flex',"
"        alignItems: 'center',"
"        justifyContent: 'space-between',"
'        gap: 14,'
"        flexWrap: 'wrap',"
'        padding: 14,'
"        background: '#111',"
"        border: '1px solid #3c3c40',"
'        borderRadius: 10,'
'      }}'
'    >'
'      <div>'
"        <div style={{ color: '#fff', fontSize: 14, fontWeight: 900 }}>DESCONTO NO SERVIÇO</div>"
"        <div style={{ color: '#777', fontSize: 11, marginTop: 4 }}>"
'          O desconto reduz somente os serviços e a comissão é calculada sobre o valor líquido.'
'        </div>'
'      </div>'
"      <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>"
'        <input'
'          type="number"'
'          min="0"'
'          max="100"'
'          step="0.01"'
'          inputMode="decimal"'
'          value={descontoPercentual}'
'          onChange={(event) => setDescontoPercentual(event.target.value)}'
"          style={{ ...campoInput, width: 110, textAlign: 'right' }}"
'        />'
'        <strong style={{ fontSize: 16 }}>%</strong>'
'      </div>'
'    </div>'
'    <div'
'      style={{'
"        display: 'flex',"
"        alignItems: 'center',"
"        justifyContent: 'space-between',"
'        gap: 14,'
"        flexWrap: 'wrap',"
'        padding: 14,'
"        background: '#111',"
"        border: '1px solid #66343a',"
'        borderRadius: 10,'
'      }}'
'    >'
'      <div>'
"        <div style={{ color: '#fff', fontSize: 14, fontWeight: 900 }}>COMISSÃO DESTA O.S.</div>"
"        <div style={{ color: '#aaa', fontSize: 11, marginTop: 4 }}>"
'          Altera somente esta O.S.; o percentual padrão do técnico permanece igual.'
'        </div>'
'      </div>'
"      <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>"
'        <input'
'          type="number"'
'          min="0"'
'          max="100"'
'          step="0.01"'
'          inputMode="decimal"'
'          aria-label="Percentual de comissão desta O.S."'
'          value={comissaoPercentual}'
'          onChange={(event) => setComissaoPercentual(event.target.value)}'
"          style={{ ...campoInput, width: 110, textAlign: 'right' }}"
'        />'
'        <strong style={{ fontSize: 16 }}>%</strong>'
'      </div>'
'    </div>'
'  </div>'
')}'
)
$blocoNovo = $linhasUI[0] + "`n" + (($linhasUI[1..($linhasUI.Count - 1)] | ForEach-Object { $indentacao + $_ }) -join "`n")
$conteudo = $conteudo.Substring(0, $indiceInicio) + $blocoNovo + $conteudo.Substring($indiceFim)

# 9. Mostrar a porcentagem editável na prévia da comissão.
$antigo = "                    <span style={resumoLabel}>COMISSÃO ({Number(ordem?.percentual_comissao ?? 0).toFixed(2).replace('.', ',')}%)</span>"
$novo = "                    <span style={resumoLabel}>COMISSÃO ({converterValorNumerico(comissaoPercentual).toFixed(2).replace('.', ',')}%)</span>"
$conteudo = Substituir-ExatamenteUmaVez $conteudo $antigo $novo 'rótulo da comissão na prévia'

# Conferir os marcadores finais antes de criar o backup.
$marcadoresObrigatorios = @(
    "const [comissaoPercentual, setComissaoPercentual] = useState('0')",
    'percentual_comissao: comissaoNumero,',
    'COMISSÃO DESTA O.S.',
    'setComissaoPercentual(valorParaInput(osAtualizada.percentual_comissao ?? 0))'
)
foreach ($item in $marcadoresObrigatorios) {
    if (-not $conteudo.Contains($item)) {
        throw "A conferência final falhou no marcador: $item. Nenhum arquivo foi alterado."
    }
}

if ($usaCRLF) {
    $conteudoFinal = $conteudo -replace "`n", "`r`n"
} else {
    $conteudoFinal = $conteudo
}

$backup = "$arquivo.bak-comissao-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
Copy-Item -LiteralPath $arquivo -Destination $backup

try {
    [System.IO.File]::WriteAllText($arquivo, $conteudoFinal, $encoding)
} catch {
    Copy-Item -LiteralPath $backup -Destination $arquivo -Force
    throw "Falha ao gravar. O arquivo original foi restaurado a partir do backup. Detalhe: $($_.Exception.Message)"
}

Write-Host ''
Write-Host 'ALTERAÇÃO APLICADA COM SUCESSO.' -ForegroundColor Green
Write-Host "Arquivo alterado: $arquivo"
Write-Host "Backup criado:    $backup"
Write-Host 'Foi alterado somente o arquivo DetalhesOrdem.tsx.'
Write-Host 'Nenhum deploy ou commit foi realizado.'
