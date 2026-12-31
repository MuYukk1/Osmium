using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;
using Windows.ApplicationModel.DataTransfer;

namespace Osmium.App.Views;

public sealed partial class ErrorCodeRow
{
    public string Code { get; }
    public string Category { get; }
    public string Description { get; }
    internal string Keywords { get; }

    internal ErrorCodeRow(JsonElement entry)
    {
        Code = entry.GetProperty("code").GetString()!;
        Category = LocalizationService.GetString("CodeRef_" + entry.GetProperty("group").GetString());
        Description = LocalizationService.GetString("CodeRef_Item_" + Code.Replace('-', '_'));
        Keywords = string.Join(" ", Code, Category, Description, entry.GetProperty("name").GetString());
    }
}

public sealed partial class SettingsPage
{
    private static ErrorCodeRow[] LoadErrorReference()
    {
        using var source = typeof(SettingsPage).Assembly.GetManifestResourceStream("Osmium.ErrorCodes")
            ?? throw new InvalidDataException();
        using var document = JsonDocument.Parse(source);
        return document.RootElement.GetProperty("entries").EnumerateArray().Select(item => new ErrorCodeRow(item)).ToArray();
    }

    private async void BtnAboutErrorCodes_Click(object sender, RoutedEventArgs args)
    {
        if (XamlRoot == null || !BtnAboutErrorCodes.IsEnabled) return;
        BtnAboutErrorCodes.IsEnabled = false;
        try
        {
            string Label(string key) => LocalizationService.GetString("CodeRef_" + key);
            var rows = LoadErrorReference();
            var categories = rows.Select(row => row.Category).Distinct().Prepend(Label("All")).ToArray();
            var filter = new ComboBox { ItemsSource = categories, SelectedIndex = 0, MaxWidth = 190 };
            AutomationProperties.SetName(filter, Label("Title"));
            var search = new TextBox { PlaceholderText = Label("Search"), MaxLength = 80, MinWidth = 60 };
            AutomationProperties.SetName(search, Label("Search"));
            var tools = new Grid { ColumnSpacing = 8 };
            tools.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            tools.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(filter, 1);
            tools.Children.Add(search);
            tools.Children.Add(filter);
            var results = new ListView
            {
                SelectionMode = ListViewSelectionMode.None,
                IsItemClickEnabled = true,
                ItemTemplate = (DataTemplate)Resources["ErrorCodeRowTemplate"],
                ItemContainerStyle = new Style(typeof(ListViewItem))
                {
                    Setters = { new Setter(HorizontalContentAlignmentProperty, HorizontalAlignment.Stretch) }
                }
            };
            var feedback = new TextBlock { FontSize = 12, Opacity = 0.8, TextWrapping = TextWrapping.Wrap };
            var panel = new Grid { RowSpacing = 10, Width = Math.Clamp(XamlRoot.Size.Width - 116, 235, 470) };
            panel.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            panel.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            panel.RowDefinitions.Add(new RowDefinition { Height = new GridLength(Math.Clamp(XamlRoot.Size.Height - 286, 125, 404)) });
            Grid.SetRow(feedback, 1);
            Grid.SetRow(results, 2);
            panel.Children.Add(tools);
            panel.Children.Add(feedback);
            panel.Children.Add(results);
            void Refresh()
            {
                var input = search.Text.Trim();
                var terms = input.Split(' ', StringSplitOptions.RemoveEmptyEntries);
                var matches = rows.Where(row => (filter.SelectedIndex <= 0 || row.Category == (filter.SelectedItem as string)) &&
                    terms.All(term => row.Keywords.Contains(term, StringComparison.OrdinalIgnoreCase)))
                    .OrderByDescending(row => row.Code.Equals(input, StringComparison.OrdinalIgnoreCase)).ToArray();
                results.ItemsSource = matches;
                if (results.IsLoaded && matches.Length > 0) results.ScrollIntoView(matches[0], ScrollIntoViewAlignment.Leading);
                feedback.Text = matches.Length == 0 ? Label("Empty") : LocalizationService.Format("CodeRef_Count", matches.Length);
            }
            search.TextChanging += (_, _) => Refresh();
            filter.SelectionChanged += (_, _) => Refresh();
            results.ItemClick += (_, click) =>
            {
                if (click.ClickedItem is not ErrorCodeRow item) return;
                try
                {
                    var data = new DataPackage();
                    data.SetText(item.Code);
                    Clipboard.SetContent(data);
                    feedback.Text = Label("Copied") + "  " + item.Code;
                }
                catch (System.Runtime.InteropServices.COMException) { feedback.Text = item.Code; }
            };
            Refresh();
            var dialog = new ContentDialog
            {
                XamlRoot = XamlRoot,
                Title = Label("Title"),
                Content = panel,
                FontFamily = this.FontFamily,
                CloseButtonText = LocalizationService.GetString("Dialog_Close")
            };
            await dialog.ShowAsync();
        }
        catch (Exception error) when (error is InvalidDataException or JsonException or IOException)
        {
            AboutUpdateStatusText.Text = LocalizationService.GetString("CodeRef_Unavailable");
        }
        finally
        {
            BtnAboutErrorCodes.IsEnabled = true;
        }
    }
}
