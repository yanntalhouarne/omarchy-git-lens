import QtQuick

// Safe plain-text wrapper preventing Qt StyledText/HTML injection from dynamic branch names or commit subjects.
Text {
  textFormat: Text.PlainText
}
