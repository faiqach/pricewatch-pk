import 'dart:convert';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;

class GroqService {
  GroqService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Future<String> generateRecommendation({
    required String prompt,
    // llama-3.1-8b-instant was retired by Groq (Dec 2026). gpt-oss-20b keeps
    // its reasoning out of the reply text, so the JSON answer parses cleanly.
    String model = 'openai/gpt-oss-20b',
  }) async {
    final apiKey = dotenv.env['GROQ_API_KEY'];
    if (apiKey == null || apiKey.isEmpty) {
      throw Exception('GROQ_API_KEY is missing');
    }

    final uri = Uri.https('api.groq.com', '/openai/v1/chat/completions');
    final body = jsonEncode({
      'model': model,
      'messages': [
        {
          'role': 'system',
          'content':
              'You are PriceWatch PK assistant. Provide short, practical agricultural guidance for Pakistan.',
        },
        {'role': 'user', 'content': prompt},
      ],
      'temperature': 0.6,
    });

    final response = await _client.post(
      uri,
      headers: {
        'Authorization': 'Bearer $apiKey',
        'Content-Type': 'application/json',
      },
      body: body,
    );

    if (response.statusCode != 200) {
      throw Exception('Groq API error: ${response.statusCode}');
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final choices = data['choices'] as List<dynamic>? ?? const [];
    if (choices.isEmpty) {
      return 'No recommendation available.';
    }

    final message = choices.first as Map<String, dynamic>;
    final content = (message['message'] as Map<String, dynamic>?)?['content'];
    return content?.toString().trim().isNotEmpty == true
        ? content.toString().trim()
        : 'No recommendation available.';
  }

  /// Generate a structured crop advisory with BUY/SELL/HOLD recommendation.
  /// Returns a map with keys: recommendation, reasoning, confidence, source
  /// ("ai" = from Groq, "basic" = rule-based fallback when the AI is unavailable).
  ///
  /// [unit] is the crop's price unit ("PKR/kg" or "PKR/40kg").
  /// The optional forecast fields come from [ForecastService]; when given, the
  /// AI is asked to explain that forecast rather than guess the future itself.
  Future<Map<String, String>> generateCropAdvisory({
    required String cropName,
    required double currentPrice,
    required double previousPrice,
    required String trend,
    required List<double> priceHistory7d,
    required String region,
    String unit = 'PKR/40kg',
    double? forecastPrice7d,
    String? forecastTrend, // "Rising" / "Stable" / "Falling"
    double? forecastChangePercent,
    String? forecastConfidence, // "High" / "Medium" / "Low"
  }) async {
    final month = DateTime.now().month;
    final seasonName = _getSeason(month);
    final trendPct = previousPrice == 0
        ? '0'
        : ((currentPrice - previousPrice) / previousPrice * 100)
            .toStringAsFixed(1);
    final String perUnit = unit == 'PKR/kg' ? 'per kg' : 'per 40kg (maund)';

    final historyStr = priceHistory7d.map((p) => p.toStringAsFixed(0)).join(', ');

    final bool hasForecast = forecastPrice7d != null && forecastTrend != null && forecastChangePercent != null;
    final String forecastBlock = hasForecast
        ? '''
7-Day Forecast (statistical trend model, already calculated): PKR ${forecastPrice7d.toStringAsFixed(0)} $perUnit in 7 days, $forecastTrend (${forecastChangePercent >= 0 ? '+' : ''}${forecastChangePercent.toStringAsFixed(1)}%), forecast confidence: ${forecastConfidence ?? 'Medium'}
'''
        : 'No forecast available (not enough price history).\n';

    final prompt = '''
Analyze the following commodity data and respond ONLY with valid JSON — no markdown, no explanation:

Commodity: $cropName
Current Price: PKR ${currentPrice.toStringAsFixed(0)} $perUnit
Previous Price: PKR ${previousPrice.toStringAsFixed(0)} $perUnit
Last Change: $trend ($trendPct%)
Recent Price History (oldest to newest, $perUnit): $historyStr
$forecastBlock
Season: $seasonName (Month: $month)
Region: $region, Pakistan

Rules:
- Base your advice on the 7-day forecast above when it is given, and explain it in simple words a farmer understands.
- Do not invent prices or percentages; only use the numbers given above.
- Your confidence must not be higher than the forecast confidence.

Respond with EXACTLY this JSON format:
{"recommendation": "BUY" or "SELL" or "HOLD", "reasoning": "2-3 sentences explaining why", "confidence": "High" or "Medium" or "Low"}
''';

    // If the AI can't be reached (no key, no internet, API error) we still
    // give basic advice below, based on the forecast, marked source=basic.
    String response = '';
    try {
      response = await generateRecommendation(prompt: prompt);
    } catch (_) {}

    // Try to parse JSON from the response
    try {
      // Find the JSON object in the response
      final jsonStart = response.indexOf('{');
      final jsonEnd = response.lastIndexOf('}');
      if (jsonStart != -1 && jsonEnd != -1) {
        final jsonStr = response.substring(jsonStart, jsonEnd + 1);
        final parsed = jsonDecode(jsonStr) as Map<String, dynamic>;
        return {
          'recommendation': (parsed['recommendation'] ?? 'HOLD').toString().toUpperCase(),
          'reasoning': (parsed['reasoning'] ?? 'Unable to analyze at this time.').toString(),
          'confidence': (parsed['confidence'] ?? 'Medium').toString(),
          'source': 'ai',
        };
      }
    } catch (_) {
      // Fall through to defaults
    }

    // Fallback: simple heuristic if AI parsing fails
    String rec = 'HOLD';
    String reasoning = 'Market conditions are stable. Monitor price movements before making decisions.';
    if (hasForecast) {
      // Follow the statistical forecast rather than just yesterday's change.
      final String pct = '${forecastChangePercent >= 0 ? '+' : ''}${forecastChangePercent.toStringAsFixed(1)}%';
      if (forecastTrend == 'Rising') {
        rec = 'HOLD';
        reasoning = 'The 7-day forecast points upward ($pct). Holding stock a little longer may get a better price.';
      } else if (forecastTrend == 'Falling') {
        rec = 'SELL';
        reasoning = 'The 7-day forecast points downward ($pct). Selling sooner may avoid lower prices.';
      } else {
        reasoning = 'The 7-day forecast is stable ($pct). No strong reason to rush buying or selling.';
      }
      return {
        'recommendation': rec,
        'reasoning': reasoning,
        'confidence': forecastConfidence ?? 'Medium',
        'source': 'basic',
      };
    }
    if (trend == 'up' && currentPrice > previousPrice) {
      rec = 'SELL';
      reasoning = 'Prices are trending upward. Consider selling to lock in profits while the market is favorable.';
    } else if (trend == 'down' && currentPrice < previousPrice) {
      rec = 'BUY';
      reasoning = 'Prices are declining. This could be a good buying opportunity if you expect a rebound.';
    }

    return {
      'recommendation': rec,
      'reasoning': reasoning,
      'confidence': 'Medium',
      'source': 'basic',
    };
  }

  String _getSeason(int month) {
    if (month >= 3 && month <= 5) return 'Rabi Harvest / Spring';
    if (month >= 6 && month <= 8) return 'Kharif Sowing / Summer';
    if (month >= 9 && month <= 11) return 'Kharif Harvest / Autumn';
    return 'Rabi Sowing / Winter';
  }
}
