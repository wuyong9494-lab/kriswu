import unittest

from scripts.lint_swiftui_accessibility import lint_swift_source


class LintSwiftUIAccessibilityTests(unittest.TestCase):
    def test_flags_geometry_reader_without_accessibility_container(self):
        code = """
        struct BadView: View {
            var body: some View {
                GeometryReader { geo in
                    Button("Go") {}
                        .accessibilityIdentifier("child.go")
                }
                .accessibilityIdentifier("root.bad")
            }
        }
        """
        violations = lint_swift_source(code, "BadView.swift")
        self.assertEqual(len(violations), 1)
        self.assertIn("GeometryReader", violations[0])

    def test_allows_geometry_reader_with_accessibility_contain(self):
        code = """
        struct GoodView: View {
            var body: some View {
                GeometryReader { geo in
                    Button("Go") {}
                        .accessibilityIdentifier("child.go")
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("root.good")
            }
        }
        """
        self.assertEqual(lint_swift_source(code, "GoodView.swift"), [])

    def test_flags_disclosure_group_with_outer_identifier(self):
        code = """
        struct BadDisclosure: View {
            @State var open = false
            var body: some View {
                DisclosureGroup("More", isExpanded: $open) {
                    TextField("Note", text: .constant(""))
                        .accessibilityIdentifier("child.note")
                }
                .accessibilityIdentifier("outer.fold")
            }
        }
        """
        violations = lint_swift_source(code, "BadDisclosure.swift")
        self.assertEqual(len(violations), 1)
        self.assertIn("DisclosureGroup", violations[0])


if __name__ == "__main__":
    unittest.main()
