abstract class AgentTool {
  String get name;
  String get description;
  Map<String, dynamic> get parametersSchema;

  Future<String> execute(Map<String, dynamic> arguments);

  Map<String, dynamic> toOpenAISchema() {
    return {
      'type': 'function',
      'function': {
        'name': name,
        'description': description,
        'parameters': parametersSchema,
      },
    };
  }

  Map<String, dynamic> toAnthropicSchema() {
    return {
      'name': name,
      'description': description,
      'input_schema': parametersSchema,
    };
  }
}
