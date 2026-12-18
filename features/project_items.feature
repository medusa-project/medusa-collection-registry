@javascript @search
Feature: Project Items
  In order to manage projects
  As a librarian
  I want to keep track of individual items associated with the projects

  Background:
    Given the project with title 'Scanning' has child items with fields:
      | barcode        | bib_id | title | author | notes       | call_number | batch   | local_title | item_title | item_number | source_media | ingested |
      | 30012323456789 | 54321  | Dogs  | Ruthie | My note     | XYZ123      | batch_1 |             |            |             |              | true     |
      | 30078923456789 | 98765  |       | CatCat | My cat note | ABC789      | batch_2 | Cats        |            | 0001        | DVD          | false    |
      | 30045623456789 | 76543  |       | Buster |             |             | batch_1 |             | Bustard    |             |              | true     |

  # Verify the project items table and confirm that item numbers
  # retain their leading zeros on the individual item page
  # and in the database.
  Scenario: Project page contains a table of items
    Given I am logged in as a project_mgr
    When I view the project with title 'Scanning'
    Then I should see the items table
    And I should see all of:
      | 30012323456789 | Dogs | Ruthie | My note | XYZ123 | batch_1 | 54321 | true |
    And I should see all of:
      | 30078923456789 | CatCat | My cat note | ABC789 | batch_2 | Cats | 98765 | DVD | false |
    And I should see 'Bustard'
    When I view the item with barcode '30078923456789'
    Then I should see all of:
      | 0001 | DVD |
    And the item with fields should exist:
      | barcode        | item_number |
      | 30078923456789 | 0001        |

  # Use the download-enabled Chromium driver and validate
  # the contents of the actual downloaded CSV file.
  @selenium_chrome_headless_downloading
  Scenario: Obtain CSV file of items
    Given I am logged in as a project_mgr
    When I view the project with title 'Scanning'
    And I click on 'Export'
    And I click on 'CSV'
    Then I should have downloaded a CSV file 'items.csv' matching:
      | 30012323456789 | 54321 | Dogs | Ruthie | 30078923456789 | 98765 | Cats | CatCat | 0001 | DVD | true |

  Scenario: View individual item page
    Given I am logged in as a project_mgr
    When I view the item with barcode '30012323456789'
    Then I should see all of:
      | 30012323456789 | 54321 | Dogs | Ruthie | true |

  Scenario: Edit an existing item
    Given I am logged in as a project_mgr
    When I view the item with barcode '30012323456789'
    And I click on 'Edit'
    And I fill in fields:
      | Title              | Toys         |
      | Author             | Buster       |
      | Unique identifier  | abc123       |
      | Creator            | Joebob       |
      | Date               | 1999-10-17   |
      | Rights information | Rights stuff |
      | Item number        | 9876         |
    And I check 'Foldout present'
    And I check 'Foldout done'
    And I check 'Item done'
    And I uncheck 'Ingested'
    And I select 'RCAM' from 'Equipment'
    And I select 'DVD' from 'Source media'
    And I click on 'Update'
    Then I should be on the view page for the project with title 'Scanning'
    And I should see all of:
      | Toys | Buster |
    And I should see none of:
      | Dogs | Ruthie |
    When I view the item with barcode '30012323456789'
    Then I should see all of:
      | Toys | Buster | abc123 | RCAM | Joebob | 1999-10-17 | Rights stuff | 9876 | DVD | false |
    And the item with fields should exist:
      | barcode        | title | foldout_present | foldout_done | item_done | ingested |
      | 30012323456789 | Toys  | true            | true         | true      | false    |

  Scenario: Create a new item with javascript interface
    Given I am logged in as a project_mgr
    When I view the project with title 'Scanning'
    And I click on 'Add Item'
    And I fill in fields:
      | Barcode | 30045623456781 |
      | Title   | Catch-22       |
      | Author  | Heller         |
    And I check 'Ingested'
    And I click on 'Create'
    And I wait for 4 of 'Item' to exist
    When I view the project with title 'Scanning'
    Then I should see all of:
      | 30045623456781 | Catch-22 | Heller |
    And the item with fields should exist:
      | barcode        | title    | author | ingested |
      | 30045623456781 | Catch-22 | Heller | true     |

  # Use a representative Alma XML response instead of connecting
  # to the live library catalog.
  #
  # Verify the actual Medusa XML parsing, controller, JavaScript
  # form population and persistence of catalog metadata.
  @catalog_lookup
  Scenario: Use auto barcode lookup with javascript interface
    Given I am logged in as a project_mgr
    When I view the project with title 'Scanning'
    And I click on 'Add Item'
    And I fill in fields:
      | Barcode | 30112017234789 |
    Then I should see all of:
      | Use | Kleinian groups |
    When I click on 'Create'
    And I wait for 4 of 'Item' to exist
    And I view the project with title 'Scanning'
    Then I should see all of:
      | Maskit | Bernard | 1153448 | 515 M379K |
    And the item with fields should exist:
      | barcode        | title           | author          | bib_id  | call_number |
      | 30112017234789 | Kleinian groups | Maskit, Bernard | 1153448 | 515 M379K   |

  # Simulate an unsuccessful Alma catalog lookup and verify
  # that the librarian receives the expected warning.
  @catalog_lookup
  Scenario: A barcode with no catalog entry shows a warning message
    Given I am logged in as a project_mgr
    When I view the project with title 'Scanning'
    And I click on 'Add Item'
    And I fill in fields:
      | Barcode | 30112017234788 |
    Then I should see 'Warning! The barcode you are attempting to retrieve is not available in the library catalog.'

  Scenario: See items from a batch
    Given I am logged in as a project_mgr
    When I view the project with title 'Scanning'
    And I click on 'batch_1'
    Then I should see all of:
      | 30012323456789 | 30045623456789 |
    And I should see none of:
      | 30078923456789 |

  Scenario: Clone an item from view page
    Given I am logged in as a project_mgr
    When I view the item with title 'Dogs'
    And I click on 'Clone'
    Then I should be on the new item page
    And there should be inputs with values:
      | 54321 | Dogs | Ruthie | XYZ123 | batch_1 |
    And there should not be inputs with values:
      | 30012323456789 |

  Scenario: Clone an item from edit page
    Given I am logged in as a project_mgr
    When I view the project with title 'Scanning'
    And I click on 'Clone'
    Then I should be on the new item page