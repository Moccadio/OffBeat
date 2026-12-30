part of '../library_screen.dart';

// Songs, albums, artists or folders: the choice under the search field.

/// What the Library shows: songs, or the songs grouped another way.
enum _View {
  songs('Songs'),
  albums('Albums'),
  artists('Artists'),
  folders('Folders');

  const _View(this.label);

  final String label;
}

/// Songs · Albums · Artists · Folders, under the search field.
class _ViewChips extends StatelessWidget {
  const _ViewChips({required this.selected, required this.onSelect});

  final _View selected;
  final ValueChanged<_View> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Row(
        children: [
          for (final view in _View.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(view.label),
                selected: view == selected,
                showCheckmark: false,
                shape: const StadiumBorder(),
                side: BorderSide.none,
                backgroundColor: colors.surfaceContainerHigh,
                selectedColor: colors.onSurface,
                labelStyle: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: view == selected ? colors.surface : colors.onSurface,
                ),
                onSelected: (_) => onSelect(view),
              ),
            ),
        ],
      ),
    );
  }
}
