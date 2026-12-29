import QtQuick
import org.kde.syntaxhighlighting

// Colours for a text file shown in quick look, picked by its name (KDE's syntax definitions, the same as Kate's).
// Its own file, loaded by a Loader: without the KDE module installed only this fails, and the text shows plain.
Item {
    id: root
    property QtObject textEdit
    property string fileName
    SyntaxHighlighter {
        textEdit: root.textEdit
        definition: Repository.definitionForFileName(root.fileName)
        theme: Repository.defaultTheme(Repository.DarkTheme)
    }
}
