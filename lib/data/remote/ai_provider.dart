/// Format API yang dipakai penyedia.
enum AiApiKind {
  /// Google Gemini (generateContent).
  gemini,

  /// Anthropic Claude (Messages API).
  anthropic,

  /// API kompatibel OpenAI (chat/completions): OpenAI, DeepSeek, Qwen,
  /// OpenRouter, Groq, Mistral, server lokal, dll.
  openai,
}

/// Penyedia AI yang bisa dipakai dengan API key milik pengguna (BYOK).
class AiProvider {
  const AiProvider({
    required this.id,
    required this.name,
    required this.kind,
    required this.defaultModel,
    required this.keyUrl,
    this.baseUrl = '',
    this.keyHint = '',
  });

  final String id;
  final String name;
  final AiApiKind kind;

  /// URL dasar API (untuk [AiApiKind.openai]); kosong pada 'custom' = isi sendiri.
  final String baseUrl;
  final String defaultModel;

  /// Tempat membuat API key (ditampilkan di modal).
  final String keyUrl;
  final String keyHint;

  bool get isCustom => id == 'custom';

  static const gemini = AiProvider(
      id: 'gemini',
      name: 'Google Gemini',
      kind: AiApiKind.gemini,
      defaultModel: 'gemini-2.5-flash',
      keyUrl: 'aistudio.google.com',
      keyHint: 'AIza…');
  static const claude = AiProvider(
      id: 'anthropic',
      name: 'Anthropic Claude',
      kind: AiApiKind.anthropic,
      defaultModel: 'claude-opus-5-5',
      keyUrl: 'platform.claude.com',
      keyHint: 'sk-ant-…');
  static const openai = AiProvider(
      id: 'openai',
      name: 'OpenAI',
      kind: AiApiKind.openai,
      baseUrl: 'https://api.openai.com/v1',
      defaultModel: 'gpt-4o-mini',
      keyUrl: 'platform.openai.com',
      keyHint: 'sk-…');
  static const deepseek = AiProvider(
      id: 'deepseek',
      name: 'DeepSeek',
      kind: AiApiKind.openai,
      baseUrl: 'https://api.deepseek.com/v1',
      defaultModel: 'deepseek-chat',
      keyUrl: 'platform.deepseek.com',
      keyHint: 'sk-…');
  static const qwen = AiProvider(
      id: 'qwen',
      name: 'Qwen (Alibaba Cloud)',
      kind: AiApiKind.openai,
      baseUrl: 'https://dashscope-intl.aliyuncs.com/compatible-mode/v1',
      defaultModel: 'qwen-plus',
      keyUrl: 'modelstudio.console.alibabacloud.com',
      keyHint: 'sk-…');
  static const openrouter = AiProvider(
      id: 'openrouter',
      name: 'OpenRouter',
      kind: AiApiKind.openai,
      baseUrl: 'https://openrouter.ai/api/v1',
      defaultModel: 'openrouter/auto',
      keyUrl: 'openrouter.ai/keys',
      keyHint: 'sk-or-…');
  static const groq = AiProvider(
      id: 'groq',
      name: 'Groq',
      kind: AiApiKind.openai,
      baseUrl: 'https://api.groq.com/openai/v1',
      defaultModel: 'llama-3.3-70b-versatile',
      keyUrl: 'console.groq.com',
      keyHint: 'gsk_…');
  static const mistral = AiProvider(
      id: 'mistral',
      name: 'Mistral',
      kind: AiApiKind.openai,
      baseUrl: 'https://api.mistral.ai/v1',
      defaultModel: 'mistral-small-latest',
      keyUrl: 'console.mistral.ai',
      keyHint: '');
  static const custom = AiProvider(
      id: 'custom',
      name: 'Lainnya (kompatibel OpenAI)',
      kind: AiApiKind.openai,
      defaultModel: '',
      keyUrl: 'penyedia pilihanmu',
      keyHint: '');

  static const all = [
    gemini,
    claude,
    openai,
    deepseek,
    qwen,
    openrouter,
    groq,
    mistral,
    custom,
  ];

  static AiProvider byId(String? id) =>
      all.firstWhere((p) => p.id == id, orElse: () => gemini);
}
