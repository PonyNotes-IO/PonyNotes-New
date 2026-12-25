import 'agent_reference.dart';

typedef AgentStarterSet = ({bool enabled, List<AgentStarterQuestion> items});

class AgentStarterQuestion {
  const AgentStarterQuestion(this.question,
      {this.isFaq = false, this.reference});

  factory AgentStarterQuestion.fromJson(Map value) {
    final reference = value['reference'];
    return AgentStarterQuestion(
      value['question'] as String,
      isFaq: value['source'] == 'faq',
      reference: reference is Map ? AgentReference.fromJson(reference) : null,
    );
  }

  final String question;
  final bool isFaq;
  final AgentReference? reference;

  List<AgentReference> withReferences(List<AgentReference> selected) {
    final source = reference;
    if (source == null ||
        selected
            .any((item) => item.kind == source.kind && item.id == source.id)) {
      return selected;
    }
    return [...selected, source];
  }
}
